import Foundation

/// Wolfmix W1 (MK1–MK3), and any lighting desk that learns MIDI, as a MIDI
/// controller. The Wolfmix has no network remote: it takes MIDI from a
/// controller plugged into its USB port. A Bluetooth MIDI adapter in that port
/// (e.g. CME WIDI Bud Pro) lets the iPad be that controller.
///
/// The app sends a fixed map, and the user links each control to what it
/// should do with the Wolfmix's own MIDI mapping:
///
///     Fader 1–16       CC 1–16      (0–127)
///     Master           CC 20
///     Speed            CC 21
///     Flash 1–16       note 36–51   (held while pressed)
///     Preset 1–16      note 60–75
///     Blackout         note 80
///     Tap              note 81
///
/// all on the device's MIDI channel. MIDI can't ask the desk where its faders
/// are, so they start where the app last left them; CCs the desk sends back on
/// the same numbers move the app's faders.
@MainActor
final class WolfmixDriver: ConsoleDriver {
    let sink = DriverSink()
    let groups: [StripGroup]
    let deviceControls: [ControlDescriptor] = []
    let traits = DriverTraits(
        reportsChanges: false, readsNames: false,
        note: "The Wolfmix does what you've mapped each control to with its MIDI mapping. Rename strips here to match (tap a strip's name)."
    )

    static let masterCC: UInt8 = 20
    static let speedCC: UInt8 = 21
    static let blackoutNote: UInt8 = 80
    static let tapNote: UInt8 = 81
    static func faderCC(_ n: Int) -> UInt8 { UInt8(n) }
    static func flashNote(_ n: Int) -> UInt8 { UInt8(35 + n) }
    static func presetNote(_ n: Int) -> UInt8 { UInt8(59 + n) }
    static let presetCount = 16

    private enum Target {
        case cc(UInt8)
        case note(UInt8)
    }

    private let transport: Transport
    private let channel: UInt8
    private var targets: [ControlID: Target] = [:]
    private var byCC: [UInt8: ControlID] = [:]
    private var parser = MIDIParser()

    init(config: DeviceConfig, transport makeTransport: TransportFactory) {
        transport = makeTransport(.midi(device: config.host))
        channel = UInt8(max(1, min(16, config.midiChannel)) - 1)
        let count = max(1, min(16, config.count))

        var targets: [ControlID: Target] = [:]
        var byCC: [UInt8: ControlID] = [:]
        func fader(_ id: String, _ label: String, cc: UInt8) -> ControlDescriptor {
            let controlID = ControlID(id)
            targets[controlID] = .cc(cc)
            byCC[cc] = controlID
            return ControlDescriptor(controlID, label, .fader(.percent))
        }
        func key(_ id: String, _ label: String, note: UInt8) -> ControlDescriptor {
            let controlID = ControlID(id)
            targets[controlID] = .note(note)
            return ControlDescriptor(controlID, label, .momentary)
        }

        groups = [
            StripGroup(id: "faders", title: "Faders", strips: (1...count).map { n in
                Strip(id: "fader.\(n)", name: "Fader \(n)", style: .playback,
                      fader: fader("fader.\(n).level", "Level", cc: Self.faderCC(n)),
                      buttons: [key("fader.\(n).flash", "Flash", note: Self.flashNote(n))])
            }),
            StripGroup(id: "presets", title: "Presets", strips: (1...Self.presetCount).map { n in
                Strip(id: "preset.\(n)", name: "Preset \(n)", style: .playback, fader: nil,
                      buttons: [key("preset.\(n).go", "Go", note: Self.presetNote(n))])
            }),
            StripGroup(id: "master", title: "Master", strips: [
                Strip(id: "master", name: "Master", style: .master,
                      fader: fader("master.level", "Master", cc: Self.masterCC),
                      buttons: [key("master.blackout", "Blackout", note: Self.blackoutNote)],
                      lowerButtons: [key("master.tap", "Tap", note: Self.tapNote)]),
                Strip(id: "speed", name: "Speed", style: .master,
                      fader: fader("speed.level", "Speed", cc: Self.speedCC))
            ])
        ]
        self.targets = targets
        self.byCC = byCC
        transport.onState = { [weak self] in self?.transportState($0) }
        transport.onReceive = { [weak self] in self?.receive($0) }
    }

    func start() {
        parser = MIDIParser()
        transport.open()
    }

    func stop() {
        transport.close()
    }

    func send(_ id: ControlID, _ value: ControlValue) {
        guard let target = targets[id] else { return }
        switch (target, value) {
        case (.cc(let cc), .level(let position)):
            transport.send(Data([0xB0 | channel, cc, UInt8((clamp01(position) * 127).rounded())]))
        case (.note(let note), .press(let down)):
            transport.send(Data(down ? [0x90 | channel, note, 127] : [0x80 | channel, note, 0]))
        case (.note(let note), .trigger):
            transport.send(Data([0x90 | channel, note, 127, 0x80 | channel, note, 0]))
        default:
            break
        }
    }

    // MARK: Private

    private func transportState(_ state: TransportState) {
        switch state {
        case .ready:
            // MIDI goes out, but nothing tells us the desk heard it.
            sink.state(.sending)
            sink.synced()
        default:
            sink.state(state.linkState)
        }
    }

    private func receive(_ data: Data) {
        for message in parser.feed(data) {
            if case let .controlChange(ch, controller, value) = message, ch == channel, let id = byCC[controller] {
                sink.value(id, .level(Double(value) / 127))
            }
        }
    }
}
