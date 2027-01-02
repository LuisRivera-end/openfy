#if os(iOS) || os(macOS)
@preconcurrency import CoreBluetooth
import Foundation

/// No restoration identifier, peripheral name, background mode or identity in the advertisement.
/// Both roles are needed so an iPhone and an Android phone can find one another.
@MainActor
final class SocialBluetooth: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: SocialWire.service)
    private let field = CBUUID(string: SocialWire.characteristic)
    private var scanner: CBCentralManager?
    private var advertiser: CBPeripheralManager?
    private var current: CBMutableService?
    private var token: Data?
    private var connecting: [UUID: CBPeripheral] = [:]
    private var seen: [UUID: Date] = [:]
    var receive: ((String) -> Void)?

    func start(_ value: String) {
        guard let next = SocialWire.token(value) else { stop(); return }
        if token == next { return }
        stop()
        token = next
        scanner = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        advertiser = CBPeripheralManager(delegate: self, queue: .main, options: [CBPeripheralManagerOptionShowPowerAlertKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 86) { [weak self] in
            if self?.token == next { self?.stop() }
        }
    }

    func stop() {
        token = nil
        if scanner?.state == .poweredOn {
            scanner?.stopScan()
            for device in connecting.values { device.delegate = nil; scanner?.cancelPeripheralConnection(device) }
        }
        if advertiser?.state == .poweredOn {
            advertiser?.stopAdvertising()
            advertiser?.removeAllServices()
        }
        scanner?.delegate = nil
        advertiser?.delegate = nil
        connecting.removeAll()
        seen.removeAll()
        scanner = nil
        advertiser = nil
        current = nil
    }

    private func stateMessage(_ state: CBManagerState) {
        switch state {
        case .unauthorized: receive?("Permite Bluetooth en Ajustes o usa el código QR.")
        case .poweredOff: receive?("Activa Bluetooth o comparte el código QR.")
        case .unsupported: receive?("Este dispositivo admite invitaciones por código QR.")
        default: break
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === scanner, token != nil else { return }
        guard central.state == .poweredOn else { stateMessage(central.state); return }
        central.scanForPeripherals(withServices: [service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === advertiser, token != nil else { return }
        guard peripheral.state == .poweredOn else { current = nil; stateMessage(peripheral.state); return }
        let item = CBMutableService(type: service, primary: true)
        item.characteristics = [CBMutableCharacteristic(type: field, properties: [.read], value: nil, permissions: [.readable])]
        current = item
        peripheral.add(item)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd item: CBService, error: Error?) {
        guard peripheral === advertiser, item === current, token != nil else { return }
        guard error == nil else { receive?("No se pudo anunciar el teléfono. Usa el código QR."); return }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service]])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        if peripheral === advertiser, error != nil { receive?("No se pudo anunciar el teléfono. Usa el código QR.") }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard peripheral === advertiser, let token, request.characteristic.uuid == field, request.offset == 0 else {
            peripheral.respond(to: request, withResult: .readNotPermitted)
            return
        }
        request.value = token
        peripheral.respond(to: request, withResult: .success)
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = device.identifier
        guard central === scanner, token != nil, connecting.count < 4, connecting[id] == nil,
              seen[id].map({ Date().timeIntervalSince($0) >= 15 }) ?? true else { return }
        seen[id] = Date()
        connecting[id] = device
        device.delegate = self
        central.connect(device, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak central, weak device] in
            guard let self, let device, central === self.scanner else { return }
            self.finish(device)
        }
    }

    private func finish(_ device: CBPeripheral) {
        guard connecting[device.identifier] === device else { return }
        connecting.removeValue(forKey: device.identifier)
        device.delegate = nil
        if scanner?.state == .poweredOn { scanner?.cancelPeripheralConnection(device) }
    }

    func centralManager(_ central: CBCentralManager, didConnect device: CBPeripheral) {
        guard central === scanner, token != nil, connecting[device.identifier] === device else { return }
        device.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect device: CBPeripheral, error: Error?) {
        if central === scanner { finish(device) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: Error?) {
        if central === scanner { finish(device) }
    }

    func peripheral(_ device: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, connecting[device.identifier] === device,
              let target = device.services?.first(where: { $0.uuid == service }) else { finish(device); return }
        device.discoverCharacteristics([field], for: target)
    }

    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor item: CBService, error: Error?) {
        guard error == nil, connecting[device.identifier] === device, item.uuid == service,
              let endpoint = item.characteristics?.first(where: { $0.uuid == field }) else { finish(device); return }
        device.readValue(for: endpoint)
    }

    func peripheral(_ device: CBPeripheral, didUpdateValueFor item: CBCharacteristic, error: Error?) {
        defer { finish(device) }
        guard token != nil, error == nil, connecting[device.identifier] === device,
              item.uuid == field, let data = item.value, data.count == 16, data != token else { return }
        receive?(data.map { String(format: "%02x", $0) }.joined())
    }
}
#endif
