#if canImport(CoreMIDI)
import CoreMIDI
import Foundation

/// The MIDI devices iOS can see right now: Bluetooth MIDI once it's paired
/// (Settings can't pair it; the app's pairing screen does), USB MIDI
/// interfaces, and network MIDI sessions.
public enum MIDIDevices {
    /// Names of the devices the app can send to.
    public static func destinationNames() -> [String] {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            if let name = name(of: MIDIGetDestination(i)), !names.contains(name) { names.append(name) }
        }
        return names
    }

    static func name(of endpoint: MIDIEndpointRef) -> String? {
        guard endpoint != 0 else { return nil }
        var name: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name) == noErr,
              let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    /// The device with this name, as a destination (to send to) or a source (to hear from).
    static func endpoint(named device: String, source: Bool) -> MIDIEndpointRef {
        let count = source ? MIDIGetNumberOfSources() : MIDIGetNumberOfDestinations()
        for i in 0..<count {
            let endpoint = source ? MIDIGetSource(i) : MIDIGetDestination(i)
            if name(of: endpoint) == device { return endpoint }
        }
        return 0
    }
}

/// MIDI to and from one device, found by name. Each `send` is whole MIDI
/// messages; each `onReceive` is the bytes of one incoming packet.
///
/// A Bluetooth device comes and goes (switched off, out of range), so the
/// transport watches for MIDI setup changes: it reports failed while the
/// device is missing and ready again as soon as it's back.
@MainActor
final class MIDITransport: Transport {
    var onState: (TransportState) -> Void = { _ in }
    var onReceive: (Data) -> Void = { _ in }

    private let device: String
    private var client = MIDIClientRef()
    private var outPort = MIDIPortRef()
    private var inPort = MIDIPortRef()
    private var destination = MIDIEndpointRef()
    private var source = MIDIEndpointRef()
    private var isOpen = false

    init(device: String) {
        self.device = device.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func open() {
        close()
        isOpen = true
        guard !device.isEmpty else {
            onState(.failed("Choose the MIDI device"))
            return
        }
        onState(.opening)
        guard makeClient() else { return }
        attach()
    }

    func close() {
        isOpen = false
        if source != 0 { MIDIPortDisconnectSource(inPort, source) }
        source = 0
        destination = 0
        onState(.idle)
    }

    func send(_ data: Data) {
        guard isOpen, destination != 0, !data.isEmpty else { return }
        let bytes = [UInt8](data)
        let size = MemoryLayout<MIDIPacketList>.size + bytes.count + 64
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIPacketList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        let packet = MIDIPacketListInit(list)
        _ = MIDIPacketListAdd(list, size, packet, 0, bytes.count, bytes)
        MIDISend(outPort, destination, list)
    }

    // MARK: Private

    private func makeClient() -> Bool {
        guard client == 0 else { return true }
        var status = MIDIClientCreateWithBlock("Show Deck" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            Task { @MainActor in self?.setupChanged() }
        }
        if status == noErr {
            status = MIDIOutputPortCreate(client, "Show Deck out" as CFString, &outPort)
        }
        if status == noErr {
            status = MIDIInputPortCreateWithBlock(client, "Show Deck in" as CFString, &inPort) { [weak self] packets, _ in
                let messages = MIDITransport.bytes(in: packets)
                guard !messages.isEmpty else { return }
                Task { @MainActor in
                    guard let self, self.isOpen else { return }
                    for bytes in messages { self.onReceive(Data(bytes)) }
                }
            }
        }
        guard status == noErr else {
            client = 0
            onState(.failed("MIDI isn't available (error \(status))"))
            return false
        }
        return true
    }

    /// Finds the device and listens to it, or reports that it's missing.
    private func attach() {
        if source != 0 { MIDIPortDisconnectSource(inPort, source) }
        destination = MIDIDevices.endpoint(named: device, source: false)
        source = MIDIDevices.endpoint(named: device, source: true)
        if source != 0 { MIDIPortConnectSource(inPort, source, nil) }
        if destination != 0 {
            onState(.ready)
        } else {
            onState(.failed("\(device) isn't connected. Switch it on, or pair it again from the device's settings in the app."))
        }
    }

    /// A device was added, removed or renamed: reattach if ours came or went.
    private func setupChanged() {
        guard isOpen else { return }
        let found = MIDIDevices.endpoint(named: device, source: false)
        if (found != 0) != (destination != 0) || (found != 0 && found != destination) {
            attach()
        }
    }

    /// The bytes of each packet in a packet list.
    nonisolated static func bytes(in packets: UnsafePointer<MIDIPacketList>) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for packet in packets.unsafeSequence() {
            let length = Int(packet.pointee.length)
            let bytes = withUnsafeBytes(of: packet.pointee.data) { Array($0.prefix(length)) }
            if !bytes.isEmpty { out.append(bytes) }
        }
        return out
    }
}
#endif
