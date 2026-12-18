import Foundation

/// Behringer X32/M32 (UDP 10023) and X Air/MR (UDP 10024), over OSC.
///
/// - Fader values are 0–1 floats on the X32 law, which is `AudioTaper`, so
///   they pass straight through.
/// - `…/mix/on` is 1 when the channel is *on* (unmuted).
/// - A query is the address with no arguments; the mixer answers with the value.
/// - The mixer only reports changes made elsewhere for ~10 s after each
///   `/xremote`, so that's renewed every few seconds. Meters work the same way
///   with `/meters`.
/// - Processing values are also 0–1 floats, each on its own linear or log
///   range. Every `ParameterSpec` here uses the mixer's own range and curve,
///   so a position is the wire value. Ranges are from Patrick-Gilles Maillot's
///   unofficial X32 OSC protocol document.
@MainActor
final class BehringerDriver: ConsoleDriver {
    let sink = DriverSink()
    let groups: [StripGroup]
    let deviceControls: [ControlDescriptor]
    let traits = DriverTraits(reportsChanges: true, readsNames: true)
    let routing: RoutingLayout

    private enum Target {
        case fader(ControlID)
        case onSwitch(ControlID) // 1 = on, so muted = 0
        case muteSwitch(ControlID) // 1 = muted (mute groups)
        case name(String)
        case parameter(ControlID) // a 0–1 float
        case choice(ControlID) // an int index
        case enable(ControlID) // 1 = on
    }

    // Processing ranges, as the mixer has them.
    static let gainSpec = ParameterSpec(-12, 60, unit: "dB")
    static let hpfSpec = ParameterSpec(20, 400, unit: "Hz", curve: .logarithmic, decimals: 0)
    static let eqFreqSpec = ParameterSpec(20, 20000, unit: "Hz", curve: .logarithmic, decimals: 0)
    static let eqGainSpec = ParameterSpec(-15, 15, unit: "dB")
    static let eqQSpec = ParameterSpec(10, 0.3, curve: .logarithmic)
    static let gateThresholdSpec = ParameterSpec(-80, 0, unit: "dB")
    static let gateRangeSpec = ParameterSpec(3, 60, unit: "dB")
    static let attackSpec = ParameterSpec(0, 120, unit: "ms", decimals: 0)
    static let holdSpec = ParameterSpec(0.02, 2000, unit: "ms", curve: .logarithmic, decimals: 2)
    static let releaseSpec = ParameterSpec(5, 4000, unit: "ms", curve: .logarithmic, decimals: 0)
    static let compThresholdSpec = ParameterSpec(-60, 0, unit: "dB")
    static let makeupSpec = ParameterSpec(0, 24, unit: "dB")
    static let ratios = ["1.1:1", "1.3:1", "1.5:1", "2:1", "2.5:1", "3:1", "4:1", "5:1", "7:1", "10:1", "20:1", "100:1"]
    static let trimSpec = ParameterSpec(-18, 18, unit: "dB")
    static let panSpec = ParameterSpec(-100, 100, decimals: 0)
    static let kneeSpec = ParameterSpec(0, 5, decimals: 0)
    static let mixSpec = ParameterSpec(0, 100, unit: "%", decimals: 0)
    static let eqTypes = ["Low cut", "Low shelf", "PEQ", "Vintage EQ", "High shelf", "High cut"]
    static let eqShapes: [FilterShape] = [.lowCut, .lowShelf, .peak, .peak, .highShelf, .highCut]
    static let gateModes = ["Expander 2:1", "Expander 3:1", "Expander 4:1", "Gate", "Ducker"]
    static let compModes = ["Compressor", "Expander"]
    static let detectors = ["Peak", "RMS"]
    static let envelopes = ["Linear", "Log"]

    /// What a strip's detail holds.
    enum Processing {
        case none
        /// An input: trim, invert, high-pass, gate, compressor, EQ with `bands`, pan, and sends to `sends` buses.
        case input(bands: Int, sends: Int, trim: Bool)
        /// A bus or main: compressor and EQ with `bands`.
        case output(bands: Int)
    }

    private let config: DeviceConfig
    private let isX32: Bool
    private let transport: Transport
    private var targets: [String: Target] = [:] // OSC address -> what it is
    private var addresses: [ControlID: String] = [:]
    /// Strip ID -> its processing addresses, read when its detail opens.
    private var detailQueries: [String: [String]] = [:]
    /// Routing page ID -> its addresses, read when the page opens.
    private var routingQueries: [String: [String]] = [:]
    private let heartbeat = Ticker()
    private let pacer = QueryPacer()
    private let routingPacer = QueryPacer()
    private var lastHeard: ContinuousClock.Instant?
    private var answered = false
    private var openedAt: ContinuousClock.Instant = .now

    init(config: DeviceConfig, transport makeTransport: TransportFactory) {
        self.config = config
        let x32 = config.kind == .behringerX32
        isX32 = x32
        transport = makeTransport(.udp(host: config.trimmedHost, port: config.port16, listenPort: nil))

        var groups: [StripGroup] = []
        var targets: [String: Target] = [:]
        var addresses: [ControlID: String] = [:]
        var detailQueries: [String: [String]] = [:]

        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        func three(_ n: Int) -> String { n < 10 ? "00\(n)" : n < 100 ? "0\(n)" : "\(n)" }

        func parameter(_ id: ControlID, _ address: String, _ label: String, _ spec: ParameterSpec) -> ControlDescriptor {
            targets[address] = .parameter(id)
            addresses[id] = address
            return ControlDescriptor(id, label, .parameter(spec))
        }

        func enable(_ id: ControlID, _ address: String, _ label: String) -> ControlDescriptor {
            targets[address] = .enable(id)
            addresses[id] = address
            return ControlDescriptor(id, label, .toggle(.enable))
        }

        func choice(_ id: ControlID, _ address: String, _ label: String, _ options: [String]) -> ControlDescriptor {
            targets[address] = .choice(id)
            addresses[id] = address
            return ControlDescriptor(id, label, .choice(options))
        }

        func send(_ id: ControlID, _ address: String, _ label: String) -> ControlDescriptor {
            targets[address] = .fader(id)
            addresses[id] = address
            return ControlDescriptor(id, label, .fader(.decibels))
        }

        func eqSection(_ id: String, _ base: String, bands: Int) -> ControlSection {
            var controls = [enable(ControlID("\(id).eq.on"), "\(base)/eq/on", "EQ on")]
            var layout: [EQBand] = []
            for band in 1...bands {
                let typeID = ControlID("\(id).eq.\(band).type")
                let freqID = ControlID("\(id).eq.\(band).freq")
                let gainID = ControlID("\(id).eq.\(band).gain")
                let qID = ControlID("\(id).eq.\(band).q")
                controls += [
                    choice(typeID, "\(base)/eq/\(band)/type", "Band \(band) type", Self.eqTypes),
                    parameter(freqID, "\(base)/eq/\(band)/f", "Band \(band) frequency", Self.eqFreqSpec),
                    parameter(gainID, "\(base)/eq/\(band)/g", "Band \(band) gain", Self.eqGainSpec),
                    parameter(qID, "\(base)/eq/\(band)/q", "Band \(band) Q", Self.eqQSpec)
                ]
                layout.append(EQBand(label: "\(band)", frequency: freqID, gain: gainID, q: qID, type: typeID, shapes: Self.eqShapes))
            }
            return ControlSection(id: "eq", title: "EQ", controls: controls, eq: EQLayout(on: ControlID("\(id).eq.on"), bands: layout))
        }

        func compSection(_ id: String, _ base: String) -> ControlSection {
            ControlSection(id: "comp", title: "Compressor", controls: [
                enable(ControlID("\(id).comp.on"), "\(base)/dyn/on", "Compressor on"),
                choice(ControlID("\(id).comp.mode"), "\(base)/dyn/mode", "Mode", Self.compModes),
                parameter(ControlID("\(id).comp.thr"), "\(base)/dyn/thr", "Threshold", Self.compThresholdSpec),
                choice(ControlID("\(id).comp.ratio"), "\(base)/dyn/ratio", "Ratio", Self.ratios),
                parameter(ControlID("\(id).comp.knee"), "\(base)/dyn/knee", "Knee", Self.kneeSpec),
                parameter(ControlID("\(id).comp.attack"), "\(base)/dyn/attack", "Attack", Self.attackSpec),
                parameter(ControlID("\(id).comp.hold"), "\(base)/dyn/hold", "Hold", Self.holdSpec),
                parameter(ControlID("\(id).comp.release"), "\(base)/dyn/release", "Release", Self.releaseSpec),
                parameter(ControlID("\(id).comp.makeup"), "\(base)/dyn/mgain", "Make-up gain", Self.makeupSpec),
                parameter(ControlID("\(id).comp.mix"), "\(base)/dyn/mix", "Mix", Self.mixSpec),
                choice(ControlID("\(id).comp.det"), "\(base)/dyn/det", "Detector", Self.detectors),
                choice(ControlID("\(id).comp.env"), "\(base)/dyn/env", "Envelope", Self.envelopes),
                enable(ControlID("\(id).comp.auto"), "\(base)/dyn/auto", "Auto time")
            ])
        }

        // A strip with a fader at `<base>/mix/fader`, on at `<base>/mix/on`
        // (or `<base>/fader` and `<base>/on` for DCAs), name at `<base>/config/name`.
        // Inputs get preamp gain on the strip; inputs, buses and mains get processing.
        func strip(_ base: String, _ name: String, _ style: StripStyle, mixPath: Bool = true,
                   confirmMute: Bool = false, headamp: String? = nil, processing: Processing = .none,
                   inputMeter: Bool = false, outputMeter: Bool = false) -> Strip {
            let id = String(base.dropFirst())
            let levelID = ControlID("\(id).level")
            let muteID = ControlID("\(id).mute")
            let fader = mixPath ? "\(base)/mix/fader" : "\(base)/fader"
            let on = mixPath ? "\(base)/mix/on" : "\(base)/on"
            targets[fader] = .fader(levelID)
            targets[on] = .onSwitch(muteID)
            targets["\(base)/config/name"] = .name(id)
            addresses[levelID] = fader
            addresses[muteID] = on

            var gain: ControlDescriptor? = nil
            if let headamp {
                gain = parameter(ControlID("\(id).gain"), headamp, "Gain", Self.gainSpec)
            }
            let before = Set(addresses.values)
            var sections: [ControlSection] = []
            switch processing {
            case .none:
                break
            case let .input(bands, sends, trim):
                var preamp: [ControlDescriptor] = []
                if trim { preamp.append(parameter(ControlID("\(id).trim"), "\(base)/preamp/trim", "Trim", Self.trimSpec)) }
                preamp += [
                    enable(ControlID("\(id).invert"), "\(base)/preamp/invert", "Phase invert"),
                    enable(ControlID("\(id).hpf.on"), "\(base)/preamp/hpon", "High-pass on"),
                    parameter(ControlID("\(id).hpf.freq"), "\(base)/preamp/hpf", "High-pass frequency", Self.hpfSpec)
                ]
                sections.append(ControlSection(id: "preamp", title: "Input", controls: preamp))
                sections.append(ControlSection(id: "gate", title: "Gate", controls: [
                    enable(ControlID("\(id).gate.on"), "\(base)/gate/on", "Gate on"),
                    choice(ControlID("\(id).gate.mode"), "\(base)/gate/mode", "Mode", Self.gateModes),
                    parameter(ControlID("\(id).gate.thr"), "\(base)/gate/thr", "Threshold", Self.gateThresholdSpec),
                    parameter(ControlID("\(id).gate.range"), "\(base)/gate/range", "Range", Self.gateRangeSpec),
                    parameter(ControlID("\(id).gate.attack"), "\(base)/gate/attack", "Attack", Self.attackSpec),
                    parameter(ControlID("\(id).gate.hold"), "\(base)/gate/hold", "Hold", Self.holdSpec),
                    parameter(ControlID("\(id).gate.release"), "\(base)/gate/release", "Release", Self.releaseSpec)
                ]))
                sections.append(compSection(id, base))
                sections.append(eqSection(id, base, bands: bands))
                var mix = [parameter(ControlID("\(id).pan"), "\(base)/mix/pan", "Pan", Self.panSpec)]
                for bus in 1...max(1, sends) {
                    mix.append(send(ControlID("\(id).send.\(bus)"), "\(base)/mix/\(two(bus))/level", "Send to bus \(bus)"))
                }
                sections.append(ControlSection(id: "sends", title: "Pan and sends", controls: mix))
            case let .output(bands):
                sections.append(compSection(id, base))
                sections.append(eqSection(id, base, bands: bands))
            }
            if !sections.isEmpty {
                detailQueries[id] = Array(Set(addresses.values).subtracting(before)).sorted()
            }
            return Strip(
                id: id, name: name, style: style,
                fader: ControlDescriptor(levelID, "Fader", .fader(.decibels)),
                buttons: [ControlDescriptor(muteID, "Mute", .toggle(.mute), needsConfirmation: confirmMute)],
                gain: gain, sections: sections,
                hasInputMeter: inputMeter, hasOutputMeter: outputMeter
            )
        }

        func muteGroups(_ count: Int) -> StripGroup {
            StripGroup(id: "mutegroups", title: "Mute Groups", strips: (1...count).map { n in
                let path = "/config/mute/\(n)"
                let muteID = ControlID("mutegroup.\(n).mute")
                targets[path] = .muteSwitch(muteID)
                addresses[muteID] = path
                return Strip(id: "mutegroup.\(n)", name: "Mute \(n)", style: .muteGroup, fader: nil,
                             buttons: [ControlDescriptor(muteID, "Mute", .toggle(.mute))])
            })
        }

        if x32 {
            // Preamp gain assumes channel n is on local input n (the X32 default).
            let inputs = (1...32).map { n in
                strip("/ch/\(two(n))", "Ch \(n)", .input, headamp: "/headamp/\(three(n - 1))/gain",
                      processing: .input(bands: 4, sends: 16, trim: true), inputMeter: true)
            }
            groups = [
                StripGroup(id: "ch", title: "Inputs", strips: inputs),
                StripGroup(id: "auxin", title: "Aux Ins", strips: (1...8).map { strip("/auxin/\(two($0))", "Aux \($0)", .input) }),
                StripGroup(id: "fxrtn", title: "FX Returns", strips: (1...8).map { strip("/fxrtn/\(two($0))", "FX \($0)", .fx) }),
                StripGroup(id: "bus", title: "Mix Buses", strips: (1...16).map { strip("/bus/\(two($0))", "Bus \($0)", .bus, processing: .output(bands: 6)) }),
                StripGroup(id: "mtx", title: "Matrices", strips: (1...6).map { strip("/mtx/\(two($0))", "Mtx \($0)", .bus, processing: .output(bands: 6)) }),
                StripGroup(id: "dca", title: "DCAs", strips: (1...8).map { strip("/dca/\($0)", "DCA \($0)", .dca, mixPath: false) }),
                StripGroup(id: "main", title: "Mains", strips: [
                    strip("/main/st", "Main LR", .master, confirmMute: true, processing: .output(bands: 6)),
                    strip("/main/m", "Mono", .master, confirmMute: true, processing: .output(bands: 6))
                ]),
                muteGroups(6)
            ]
        } else {
            let inputs = (1...16).map { n in
                strip("/ch/\(two(n))", "Ch \(n)", .input, headamp: "/headamp/\(two(n))/gain",
                      processing: .input(bands: 4, sends: 6, trim: false), inputMeter: true)
            }
            groups = [
                StripGroup(id: "ch", title: "Inputs", strips: inputs + [strip("/rtn/aux", "Aux In", .input, inputMeter: true)]),
                StripGroup(id: "rtn", title: "FX Returns", strips: (1...4).map { strip("/rtn/\($0)", "FX \($0)", .fx, inputMeter: true) }),
                StripGroup(id: "bus", title: "Buses", strips: (1...6).map { strip("/bus/\($0)", "Bus \($0)", .bus, processing: .output(bands: 6), outputMeter: true) }
                    + (1...4).map { strip("/fxsend/\($0)", "FX Send \($0)", .fx, outputMeter: true) }),
                StripGroup(id: "dca", title: "DCAs", strips: (1...4).map { strip("/dca/\($0)", "DCA \($0)", .dca, mixPath: false) }),
                StripGroup(id: "main", title: "Main", strips: [strip("/lr", "Main LR", .master, confirmMute: true, processing: .output(bands: 6), outputMeter: true)]),
                muteGroups(4)
            ]
        }
        var routingQueries: [String: [String]] = [:]
        if x32 {
            func route(_ page: String, _ id: String, _ address: String, _ label: String, _ options: [String]) -> ControlDescriptor {
                routingQueries[page, default: []].append(address)
                return choice(ControlID("route.\(id)"), address, label, options)
            }
            routing = Self.x32Routing(route)
        } else {
            routing = RoutingLayout(note: "X Air routing (the In/Out page in X Air Edit) isn't mapped yet: its paths couldn't be confirmed against the mixer's parameter list. Patch from X Air Edit for now.")
        }
        self.groups = groups
        self.targets = targets
        self.addresses = addresses
        self.detailQueries = detailQueries
        self.routingQueries = routingQueries
        deviceControls = [
            x32
                ? ControlDescriptor("scene", "Recall scene", .number(0...99), needsConfirmation: true)
                : ControlDescriptor("scene", "Load snapshot", .number(1...64), needsConfirmation: true)
        ]

        transport.onState = { [weak self] in self?.transportState($0) }
        transport.onReceive = { [weak self] in self?.receive($0) }
    }

    func start() {
        answered = false
        lastHeard = nil
        transport.open()
    }

    func stop() {
        heartbeat.stop()
        pacer.stop()
        routingPacer.stop()
        transport.close()
    }

    func send(_ id: ControlID, _ value: ControlValue) {
        if id == "scene", case .number(let n) = value {
            transport.send(OSCMessage(isX32 ? "/-action/goscene" : "/-snap/load", [.int(Int32(n))]).encoded())
            return
        }
        guard let address = addresses[id], let target = targets[address] else { return }
        switch (target, value) {
        case (.fader, .level(let position)), (.parameter, .level(let position)):
            transport.send(OSCMessage(address, [.float(Float(clamp01(position)))]).encoded())
        case (.onSwitch, .on(let muted)):
            transport.send(OSCMessage(address, [.int(muted ? 0 : 1)]).encoded())
        case (.muteSwitch, .on(let muted)), (.enable, .on(let muted)):
            transport.send(OSCMessage(address, [.int(muted ? 1 : 0)]).encoded())
        case (.choice, .number(let index)):
            transport.send(OSCMessage(address, [.int(Int32(index))]).encoded())
        default:
            break
        }
    }

    func detailOpened(_ stripID: String) {
        for address in detailQueries[stripID] ?? [] {
            transport.send(OSCMessage(address).encoded())
        }
    }

    func routingOpened(_ pageID: String) {
        let queries = (routingQueries[pageID] ?? []).map { OSCMessage($0).encoded() }
        routingPacer.run(queries, send: { [weak self] in self?.transport.send($0) }, done: {})
    }

    // MARK: Routing

    /// Input block sources (`/config/routing/IN/…`, `/PLAY/…`).
    static let inputBlockSources = RoutingLists.blocks("Local", count: 32) + RoutingLists.blocks("AES50-A", count: 48)
        + RoutingLists.blocks("AES50-B", count: 48) + RoutingLists.blocks("Card", count: 32) + RoutingLists.blocks("User In", count: 32)
    /// Aux In 1-6 sources.
    static let auxBlockSources: [String] = ["Aux 1-6"] + ["Local", "AES50-A", "AES50-B", "Card", "User In"].flatMap { name in
        ["1-2", "1-4", "1-6"].map { "\(name) \($0)" }
    }
    /// Blocks of 8 for AES50 and card outputs.
    static let outputBlockSources = RoutingLists.blocks("Local", count: 32) + RoutingLists.blocks("AES50-A", count: 48)
        + RoutingLists.blocks("AES50-B", count: 48) + RoutingLists.blocks("Card", count: 32)
        + ["Out 1-8", "Out 9-16", "P16 1-8", "P16 9-16", "Aux Out 1-6 / Mon", "Aux In 1-6 / TB"]
        + RoutingLists.blocks("User Out", count: 48) + RoutingLists.blocks("User In", count: 32)
    /// Blocks of 4 for the XLR outputs: the first half of each 8 for XLR 1-4 and 9-12, the second for 5-8 and 13-16.
    static func xlrBlockSources(secondHalf: Bool) -> [String] {
        func quads(_ name: String, _ count: Int) -> [String] {
            stride(from: 1, through: count, by: 8).map { start in
                let first = secondHalf ? start + 4 : start
                return "\(name) \(first)-\(first + 3)"
            }
        }
        return quads("Local", 32) + quads("AES50-A", 48) + quads("AES50-B", 48) + quads("Card", 32)
            + quads("Out", 16) + quads("P16", 16) + ["Aux Out / CR", "Aux In / TB"] + quads("User Out", 48) + quads("User In", 32)
    }
    /// What an output socket plays (`/outputs/…/src`).
    static let outputSignalSources: [String] = ["Off", "Main L", "Main R", "M/C"]
        + RoutingLists.numbered("MixBus", 16) + RoutingLists.numbered("Matrix", 6)
        + RoutingLists.numbered("Ch", 32) + RoutingLists.numbered("Aux", 8)
        + ["FX 1L", "FX 1R", "FX 2L", "FX 2R", "FX 3L", "FX 3R", "FX 4L", "FX 4R"]
        + ["Monitor L", "Monitor R", "Talkback"]
    /// Where in the path it's taken (`/outputs/…/pos`).
    static let outputTaps = ["Analog in", "Analog in +M", "Input", "Input +M", "Pre EQ", "Pre EQ +M",
                             "Post EQ", "Post EQ +M", "Pre fader", "Pre fader +M", "Post fader"]
    static let userInSources: [String] = ["Off"] + RoutingLists.numbered("Local", 32) + RoutingLists.numbered("AES50-A", 48)
        + RoutingLists.numbered("AES50-B", 48) + RoutingLists.numbered("Card", 32) + RoutingLists.numbered("Aux In", 6)
        + ["Talkback int", "Talkback ext"]
    static let userOutSources: [String] = userInSources + RoutingLists.numbered("Out", 16) + RoutingLists.numbered("P16", 16)
        + RoutingLists.numbered("Aux Out", 6) + ["Monitor L", "Monitor R"]

    /// The X32's Routing screen, tab by tab.
    static func x32Routing(_ route: (String, String, String, String, [String]) -> ControlDescriptor) -> RoutingLayout {
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        let inBlocks = ["1-8", "9-16", "17-24", "25-32"]
        let aesBlocks = inBlocks + ["33-40", "41-48"]

        func inputs(_ mode: String, _ title: String, note: String?) -> RoutingSection {
            let tag = mode.lowercased()
            var rows = inBlocks.map { block in
                RoutingRow(id: "\(tag).\(block)", label: "Inputs \(block)",
                           controls: [route("home", "\(tag).\(block)", "/config/routing/\(mode)/\(block)", "Source", inputBlockSources)])
            }
            rows.append(RoutingRow(id: "\(tag).aux", label: "Aux In 1-6",
                                   controls: [route("home", "\(tag).aux", "/config/routing/\(mode)/AUX", "Source", auxBlockSources)]))
            return RoutingSection(id: tag, title: title, note: note, rows: rows)
        }

        func outputs(_ page: String, _ path: String, _ label: String, _ count: Int) -> RoutingSection {
            RoutingSection(id: path, title: label, rows: (1...count).map { n in
                let base = "/outputs/\(path)/\(two(n))"
                return RoutingRow(id: "\(path).\(n)", label: "\(label) \(n)", controls: [
                    route(page, "\(path).\(n).src", "\(base)/src", "Source", outputSignalSources),
                    route(page, "\(path).\(n).pos", "\(base)/pos", "Tap", outputTaps)
                ])
            })
        }

        func blocks(_ page: String, _ path: String, _ label: String, _ list: [String]) -> RoutingSection {
            RoutingSection(id: path, title: label, rows: list.map { block in
                RoutingRow(id: "\(path).\(block)", label: "\(label) \(block)",
                           controls: [route(page, "\(path).\(block)", "/config/routing/\(path)/\(block)", "Source", outputBlockSources)])
            })
        }

        let mode = RoutingSection(id: "mode", title: "Input mode", rows: [
            RoutingRow(id: "mode", label: "Channels use", controls: [route("home", "mode", "/-config/routing/routswitch", "Mode", ["Record (IN)", "Play (PLAY)"])])
        ])
        let xlr = RoutingSection(id: "xlr", title: "XLR Out", rows: ["1-4", "5-8", "9-12", "13-16"].enumerated().map { i, block in
            RoutingRow(id: "xlr.\(block)", label: "XLR Out \(block)",
                       controls: [route("xlr", "xlr.\(block)", "/config/routing/OUT/\(block)", "Source", xlrBlockSources(secondHalf: i % 2 == 1))])
        })

        return RoutingLayout(pages: [
            RoutingPage(id: "home", title: "Home", symbol: "house", note: "Which sockets feed channels 1-32 and Aux In 1-6, in blocks of eight. Play is the set used for virtual soundcheck.", sections: [
                mode,
                inputs("IN", "Record", note: nil),
                inputs("PLAY", "Play", note: "Used when channels are switched to Play.")
            ]),
            RoutingPage(id: "out", title: "Out 1-16", symbol: "rectangle.portrait.and.arrow.right",
                        note: "What each of the 16 outputs plays, and where it's tapped. XLR Out decides which sockets these reach.",
                        sections: [outputs("out", "main", "Out", 16)]),
            RoutingPage(id: "aux", title: "Aux Out", symbol: "rectangle.portrait.and.arrow.right",
                        sections: [outputs("aux", "aux", "Aux Out", 6), outputs("aux", "aes", "AES/EBU", 2), outputs("aux", "rec", "Rec Out", 2)]),
            RoutingPage(id: "p16", title: "P16 Out", symbol: "headphones",
                        note: "The 16 personal-monitor (Ultranet) feeds.",
                        sections: [outputs("p16", "p16", "P16", 16)]),
            RoutingPage(id: "card", title: "Card Out", symbol: "sdcard",
                        sections: [blocks("card", "CARD", "Card", inBlocks)]),
            RoutingPage(id: "aes50a", title: "AES50-A", symbol: "cable.connector",
                        sections: [blocks("aes50a", "AES50A", "AES50-A", aesBlocks)]),
            RoutingPage(id: "aes50b", title: "AES50-B", symbol: "cable.connector",
                        sections: [blocks("aes50b", "AES50B", "AES50-B", aesBlocks)]),
            RoutingPage(id: "xlr", title: "XLR Out", symbol: "rectangle.connected.to.line.below",
                        note: "Which signals reach the rear XLR sockets, four at a time.", sections: [xlr]),
            RoutingPage(id: "userin", title: "User In", symbol: "person.crop.square",
                        note: "Single-channel patching. Pick a User In block on Home to use it.",
                        sections: [RoutingSection(id: "userin", title: "User In", rows: (1...32).map { n in
                            RoutingRow(id: "userin.\(n)", label: "User In \(n)",
                                       controls: [route("userin", "userin.\(n)", "/config/userrout/in/\(two(n))", "Source", userInSources)])
                        })]),
            RoutingPage(id: "userout", title: "User Out", symbol: "person.crop.square",
                        note: "Single-channel patching. Pick a User Out block on an output tab to use it.",
                        sections: [RoutingSection(id: "userout", title: "User Out", rows: (1...48).map { n in
                            RoutingRow(id: "userout.\(n)", label: "User Out \(n)",
                                       controls: [route("userout", "userout.\(n)", "/config/userrout/out/\(two(n))", "Source", userOutSources)])
                        })])
        ])
    }

    // MARK: Private

    private func transportState(_ state: TransportState) {
        sink.state(state.linkState)
        guard state == .ready else {
            heartbeat.stop()
            return
        }
        // UDP is "ready" at once; the mixer is only there once it answers.
        openedAt = .now
        heartbeat.start(every: 4, immediately: true) { [weak self] in self?.pulse() }
    }

    private func pulse() {
        transport.send(OSCMessage("/xremote").encoded())
        transport.send(OSCMessage("/xinfo").encoded())
        // Renew the meter subscription (it lapses after ~10 s, like /xremote).
        transport.send(OSCMessage("/meters", [.string("/meters/1"), .int(0)]).encoded())
        let now = ContinuousClock.now
        if let lastHeard {
            if now - lastHeard > .seconds(10) {
                heartbeat.stop()
                sink.state(.failed("The mixer stopped answering"))
            }
        } else if now - openedAt > .seconds(7) {
            heartbeat.stop()
            sink.state(.failed("No answer from \(config.trimmedHost):\(config.port)"))
        }
    }

    private func receive(_ data: Data) {
        lastHeard = .now
        if !answered {
            answered = true
            sink.state(.connected)
            readEverything()
        }
        for message in OSCMessage.decode(data) {
            if message.address == "/meters/1", case .blob(let blob)? = message.arguments.first {
                if let readings = Self.meterReadings(blob, x32: isX32) { sink.meters(readings) }
                continue
            }
            guard let target = targets[message.address], let argument = message.arguments.first else { continue }
            switch target {
            case .fader(let id), .parameter(let id):
                if let v = argument.number { sink.value(id, .level(clamp01(v))) }
            case .onSwitch(let id):
                if let v = argument.number { sink.value(id, .on(v < 0.5)) }
            case .muteSwitch(let id), .enable(let id):
                if let v = argument.number { sink.value(id, .on(v >= 0.5)) }
            case .choice(let id):
                if let v = argument.number { sink.value(id, .number(Int(v))) }
            case .name(let stripID):
                if let name = argument.string { sink.name(stripID, name) }
            }
        }
    }

    /// Strip levels, faders, mutes and names: what the strips show. Processing
    /// is read when a strip's detail opens, so connecting stays quick.
    private func readEverything() {
        let processing = Set(detailQueries.values.joined()).union(routingQueries.values.joined())
        let queries = targets.keys.filter { !processing.contains($0) || $0.hasPrefix("/headamp/") }
            .sorted()
            .map { OSCMessage($0).encoded() }
        pacer.run(queries, send: { [weak self] in self?.transport.send($0) }) { [weak self] in
            // Give the last answers a moment to arrive.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                self?.sink.synced()
            }
        }
    }

    /// `/meters/1` is a blob: a little-endian count, then that many values.
    /// X Air sends 16-bit values in 1/256 dB (40 of them: channels 1–16, aux
    /// in L/R, FX returns 1–4 L/R, buses 1–6, FX sends 1–4, main L/R, monitor
    /// L/R). The X32 sends 32-bit floats, linear, with channels 1–32 first.
    static func meterReadings(_ blob: Data, x32: Bool) -> [String: MeterReading]? {
        let bytes = [UInt8](blob)
        guard bytes.count >= 4 else { return nil }
        let count = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        var levels: [Double] = [] // meter positions
        if bytes.count >= 4 + count * 4, x32 {
            for i in 0..<count {
                let o = 4 + i * 4
                let bits = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
                levels.append(MeterReading.position(amplitude: Double(Float(bitPattern: bits))))
            }
        } else if bytes.count >= 4 + count * 2 {
            for i in 0..<count {
                let o = 4 + i * 2
                let raw = Int16(bitPattern: UInt16(bytes[o]) | UInt16(bytes[o + 1]) << 8)
                levels.append(MeterReading.position(decibels: Double(raw) / 256))
            }
        } else {
            return nil
        }

        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        var readings: [String: MeterReading] = [:]
        if x32 {
            for i in 0..<min(32, levels.count) { readings["ch/\(two(i + 1))"] = MeterReading(input: levels[i]) }
            return readings
        }
        guard levels.count >= 38 else { return nil }
        for i in 0..<16 { readings["ch/\(two(i + 1))"] = MeterReading(input: levels[i]) }
        readings["rtn/aux"] = MeterReading(input: max(levels[16], levels[17]))
        for i in 0..<4 { readings["rtn/\(i + 1)"] = MeterReading(input: max(levels[18 + i * 2], levels[19 + i * 2])) }
        for i in 0..<6 { readings["bus/\(i + 1)"] = MeterReading(output: levels[26 + i]) }
        for i in 0..<4 { readings["fxsend/\(i + 1)"] = MeterReading(output: levels[32 + i]) }
        readings["lr"] = MeterReading(output: max(levels[36], levels[37]))
        return readings
    }
}
