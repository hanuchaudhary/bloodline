import CoreBluetooth
import IOBluetooth

/// The paired earbuds as the system sees them. Every call returns at once; results arrive as events.
@MainActor protocol BudsDevice: AnyObject {
    var onEvent: (BudsEvent) -> Void { get set }
    func start()
    func connect()
    func disconnect()
    /// Ends in `channelOpened` or `channelClosed`.
    func openChannel()
    /// Causes no event.
    func closeChannel()
    func write(_ bytes: [UInt8])
}

enum BudsEvent: Equatable, Sendable {
    /// The earbuds as found by a look through the paired devices.
    case found(name: String, isConnected: Bool)
    /// No such earbuds are paired.
    case missing
    case connected(name: String)
    case connectFailed
    case disconnected
    case channelOpened
    case channelClosed
    case received([UInt8])
}

/// `BudsDevice` over IOBluetooth, which may call back on a queue of its own. Touches Bluetooth only after `start()`.
@MainActor final class BluetoothBuds: NSObject, BudsDevice {
    var onEvent: (BudsEvent) -> Void = { _ in }

    /// aeac4a03-dff5-498f-843a-34487cf133eb
    private static let service: [UInt8] = [
        0xAE, 0xAC, 0x4A, 0x03, 0xDF, 0xF5, 0x49, 0x8F, 0x84, 0x3A, 0x34, 0x48, 0x7C, 0xF1, 0x33, 0xEB,
    ]

    /// Tells when the user has allowed Bluetooth, and when it is switched on.
    private var central: CBCentralManager?
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNote: IOBluetoothUserNotification?
    private var isOpening = false
    /// The cached channel number did not work, so ask the earbuds again.
    private var needsQuery = false

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    /// Continues a callback on the main thread, in order.
    private nonisolated func onMain(_ body: @escaping @MainActor (BluetoothBuds) -> Void) {
        nonisolated(unsafe) let body = body
        DispatchQueue.main.async { MainActor.assumeIsolated { body(self) } }
    }

    private func scan() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter(Self.isBuds)
        if let found = paired.first(where: { $0.isConnected() }) ?? paired.first {
            device = found
            if found.isConnected() { watchDisconnect(found) }
            onEvent(.found(name: Self.name(found), isConnected: found.isConnected()))
        } else {
            device = nil
            onEvent(.missing)
        }
        if connectNote == nil {
            connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(didConnect(_:device:)))
        }
    }

    private static func isBuds(_ device: IOBluetoothDevice) -> Bool {
        if record(device) != nil { return true }
        guard device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio), let name = device.name else { return false }
        return name.hasPrefix("CMF") || name.hasPrefix("Nothing")
    }

    private static func record(_ device: IOBluetoothDevice) -> IOBluetoothSDPServiceRecord? {
        device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: service, length: service.count))
    }

    /// Never `nameOrAddress`, which can show the address.
    private static func name(_ device: IOBluetoothDevice) -> String { device.name ?? "Earbuds" }

    private func watchDisconnect(_ device: IOBluetoothDevice) {
        disconnectNote?.unregister()
        disconnectNote = device.register(forDisconnectNotification: self, selector: #selector(didDisconnect(_:device:)))
    }

    @objc private nonisolated func didConnect(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let new = device
        onMain { $0.arrived(new) }
    }

    private func arrived(_ new: IOBluetoothDevice) {
        guard Self.isBuds(new) else { return }
        if let device, device.isConnected(), !device.isEqual(new) { return }
        device = new
        watchDisconnect(new)
        onEvent(.connected(name: Self.name(new)))
    }

    @objc private nonisolated func didDisconnect(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        onMain { $0.left() }
    }

    private func left() {
        disconnectNote?.unregister()
        disconnectNote = nil
        closeChannel()
        onEvent(.disconnected)
        // The earbuds may have been removed from this Mac, or another pair may be there.
        scan()
    }

    func connect() {
        guard let device else { return onEvent(.connectFailed) }
        if device.isConnected() { return onEvent(.connected(name: Self.name(device))) }
        if device.openConnection(self) != kIOReturnSuccess { onEvent(.connectFailed) }
    }

    @objc(connectionComplete:status:) private nonisolated func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        onMain { $0.dialled() }
    }

    private func dialled() {
        guard let device, device.isConnected() else { return onEvent(.connectFailed) }
        watchDisconnect(device)
        onEvent(.connected(name: Self.name(device)))
    }

    func disconnect() {
        guard let device else { return }
        // The only call that waits for the radio, so it must not run on the main thread.
        nonisolated(unsafe) let target = device
        DispatchQueue.global(qos: .userInitiated).async { target.closeConnection() }
    }

    func openChannel() {
        // Both the query and the channel would connect earbuds that are away.
        guard let device, device.isConnected() else { return onEvent(.channelClosed) }
        isOpening = true
        if !needsQuery, let record = Self.record(device) {
            open(record, on: device)
        } else if device.performSDPQuery(self) != kIOReturnSuccess {
            fail()
        }
    }

    @objc(sdpQueryComplete:status:) private nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        onMain { $0.queried(status) }
    }

    private func queried(_ status: IOReturn) {
        guard isOpening, channel == nil else { return }
        guard status == kIOReturnSuccess, let device, device.isConnected(), let record = Self.record(device) else { return fail() }
        open(record, on: device)
    }

    private func open(_ record: IOBluetoothSDPServiceRecord, on device: IOBluetoothDevice) {
        var id: BluetoothRFCOMMChannelID = 0
        var opening: IOBluetoothRFCOMMChannel?
        guard record.getRFCOMMChannelID(&id) == kIOReturnSuccess,
              device.openRFCOMMChannelAsync(&opening, withChannelID: id, delegate: self) == kIOReturnSuccess
        else { return fail() }
        if isOpening { channel = opening }
    }

    private func fail() {
        closeChannel()
        needsQuery = true
        onEvent(.channelClosed)
    }

    func closeChannel() {
        if isOpening { needsQuery = true }
        isOpening = false
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
    }

    func write(_ bytes: [UInt8]) {
        guard let channel else { return }
        // Must stay valid until `rfcommChannelWriteComplete`.
        let copy = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 1)
        copy.copyMemory(from: bytes, byteCount: bytes.count)
        if channel.writeAsync(copy, length: UInt16(bytes.count), refcon: copy) != kIOReturnSuccess { copy.deallocate() }
    }
}

extension BluetoothBuds: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn, .poweredOff, .unsupported: scan()
        case .unauthorized: onEvent(.missing)
        default: break
        }
    }
}

extension BluetoothBuds: IOBluetoothRFCOMMChannelDelegate {
    nonisolated func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        nonisolated(unsafe) let opened = rfcommChannel
        onMain { $0.opened(opened, error) }
    }

    private func opened(_ opened: IOBluetoothRFCOMMChannel?, _ error: IOReturn) {
        guard isOpening else { return }
        guard error == kIOReturnSuccess else { return fail() }
        isOpening = false
        needsQuery = false
        channel = opened
        onEvent(.channelOpened)
    }

    nonisolated func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        nonisolated(unsafe) let closed = rfcommChannel
        onMain { if $0.channel === closed { $0.fail() } }
    }

    nonisolated func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let dataPointer else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        onMain { $0.onEvent(.received(bytes)) }
    }

    nonisolated func rfcommChannelWriteComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn) {
        refcon?.deallocate()
    }
}
