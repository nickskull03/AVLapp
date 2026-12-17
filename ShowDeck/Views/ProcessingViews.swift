import ShowKit
import SwiftUI

// MARK: - A whole section, drawn

/// What the knob panel at the bottom is adjusting: a section, and for an EQ, which band.
struct ProcessingFocus: Equatable {
    var section: String
    var band: Int?
}

/// One processing section of a strip, drawn instead of listed: the EQ as a
/// curve, dynamics as a transfer curve, filters as a filter curve, pan and
/// sends as a pan bar and small faders, switches as lit buttons. Its knobs
/// live in the one panel at the bottom, which follows what you pick.
struct ProcessingSectionView: View {
    let device: Device
    let strip: Strip
    let section: ControlSection
    @Binding var focus: ProcessingFocus?

    private var isFocused: Bool { focus?.section == section.id }

    private func focusHere() {
        if !isFocused { focus = ProcessingFocus(section: section.id, band: focus?.band) }
    }

    var body: some View {
        let eq = section.eq.flatMap { $0.bands.isEmpty ? nil : $0 }
        let dynamics = eq == nil ? DynamicsLayout(section: section) : nil
        let filters = eq == nil && dynamics == nil ? FilterLayout(section: section) : nil
        let mix = eq == nil && dynamics == nil ? MixLayout(section: section) : nil
        let isInput = ["input", "preamp"].contains(section.id)

        var handled = Set<ControlID>()
        if let eq { handled.formUnion(EQBandEditor.controls(of: eq)) }
        if let dynamics { handled.formUnion(dynamics.handled) }
        if let filters { handled.formUnion(filters.handled) }
        if let mix { handled.formUnion(mix.handled) }
        let rest = section.controls.filter { !handled.contains($0.id) }
        let knobs = AdjusterPanel.knobs(strip: strip, section: section, band: nil)

        let band = Binding<Int?>(
            get: { isFocused ? (focus?.band ?? 0) : nil },
            set: { focus = ProcessingFocus(section: section.id, band: $0) }
        )

        return VStack(alignment: .leading, spacing: 16) {
            if isInput && strip.hasInputMeter {
                InputMeterView(meter: device.meterState(strip.id))
            }
            // Switches first: on/off, phase, 48 V sit above what they switch.
            ControlTiles(device: device, controls: rest)
            if let eq {
                EQGraphView(device: device, layout: eq, controls: section.controls, selected: band)
            }
            if let dynamics {
                DynamicsView(device: device, stripID: strip.id, layout: dynamics, controls: section.controls, onGrab: focusHere)
            }
            if let filters {
                FilterGraphView(device: device, layout: filters, controls: section.controls, onGrab: focusHere)
            }
            if let mix {
                MixView(device: device, layout: mix, controls: section.controls)
            }
            ControlChoices(device: device, controls: rest)
            if eq != nil || !knobs.isEmpty {
                AdjustButton(device: device, title: eq == nil ? "Adjust" : "Adjust bands",
                             controls: eq == nil ? knobs.map { $0.0 } : [], isFocused: isFocused, action: focusHere)
            }
            // Anything else (commands, numbers) as before.
            ForEach(rest.filter(ControlTiles.isOther)) { control in
                ControlRow(device: device, control: control)
            }
        }
        .disabled(!device.isLive)
    }
}

/// A section's settings in one line, read-only; tap to put them in the knob panel.
struct AdjustButton: View {
    let device: Device
    let title: String
    let controls: [ControlDescriptor]
    let isFocused: Bool
    let action: () -> Void

    private var summary: String {
        controls.prefix(4).compactMap { control -> String? in
            guard case .parameter(let spec) = control.kind, let p = device.control(control.id).value?.level else { return nil }
            return "\(EQBandEditor.shortLabel(control.label)) \(spec.text(at: p))"
        }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "dial.medium")
                VStack(alignment: .leading, spacing: 2) {
                    Text(isFocused ? "In the panel below" : title).font(.footnote.weight(.semibold))
                    if !summary.isEmpty {
                        Text(summary).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isFocused ? "checkmark.circle.fill" : "chevron.down.circle")
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .foregroundStyle(Color.primary)
            .background(isFocused ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isFocused ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressStyle(cornerRadius: 8))
    }
}

/// The one set of knobs, pinned under the strip's settings. It shows whatever
/// is picked: a section's settings, or an EQ band's type, frequency, gain and width.
struct AdjusterPanel: View {
    let device: Device
    let strip: Strip
    let section: ControlSection
    @Binding var focus: ProcessingFocus?

    /// The knobs for a section: its adjustable settings (the strip's gain first
    /// for the input), or one EQ band's. Sends stay as faders in the section.
    static func knobs(strip: Strip, section: ControlSection, band: Int?) -> [(ControlDescriptor, ParameterSpec)] {
        var list: [ControlDescriptor]
        if let eq = section.eq, !eq.bands.isEmpty {
            let b = eq.bands[safe: band ?? 0] ?? eq.bands[0]
            let ids = [b.frequency, b.gain, b.q].compactMap { $0 }
            list = ids.compactMap { id in section.controls.first { $0.id == id } }
        } else {
            let sends = Set(MixLayout(section: section)?.sends ?? [])
            list = section.controls.filter { !sends.contains($0.id) }
            if ["input", "preamp"].contains(section.id), let gain = strip.gain { list.insert(gain, at: 0) }
        }
        return list.compactMap { control in
            if case .parameter(let spec) = control.kind { return (control, spec) }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(section.title).font(.subheadline.weight(.bold))
                Spacer()
                Button {
                    focus = nil
                } label: {
                    Image(systemName: "chevron.down.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Hide the knobs")
            }
            if let eq = section.eq, !eq.bands.isEmpty {
                EQBandEditor(device: device, layout: eq, controls: section.controls, selected: Binding(
                    get: { focus?.band ?? 0 },
                    set: { focus = ProcessingFocus(section: section.id, band: $0) }
                ))
            } else {
                let knobs = Self.knobs(strip: strip, section: section, band: nil)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(knobs.indices, id: \.self) { i in
                            KnobView(device: device, control: knobs[i].0, spec: knobs[i].1)
                                .frame(width: 70)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .disabled(!device.isLive)
    }
}

// MARK: - Switches, knobs and options

/// On/off settings as buttons that light up.
struct ControlTiles: View {
    let device: Device
    let controls: [ControlDescriptor]

    /// Dynamics on switches are drawn by DynamicsView, which is passed the section's controls.
    static func isTile(_ control: ControlDescriptor) -> Bool {
        if case .toggle = control.kind { return true }
        return false
    }

    static func isOther(_ control: ControlDescriptor) -> Bool {
        switch control.kind {
        case .toggle, .parameter, .choice, .fader: return false
        default: return true
        }
    }

    var body: some View {
        let tiles = controls.filter(Self.isTile)
        if !tiles.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                ForEach(tiles) { SwitchTile(device: device, control: $0) }
            }
        }
    }
}

struct SwitchTile: View {
    let device: Device
    let control: ControlDescriptor

    @State private var confirming = false

    private var isOn: Bool { device.control(control.id).value?.isOn ?? false }

    /// Phantom power can damage a ribbon mic or pop the PA: ask before turning it on.
    private var asksFirst: Bool {
        let label = control.label.lowercased()
        return label.contains("phantom") || label.contains("48")
    }

    private var symbol: String {
        let label = control.label.lowercased()
        if label.contains("phantom") || label.contains("48") { return "bolt.fill" }
        if label.contains("phase") || label.contains("invert") || label.contains("polarity") { return "circle.slash" }
        if label.contains("cut") || label.contains("pass") || label.contains("hpf") { return "line.diagonal" }
        return "power"
    }

    var body: some View {
        Button {
            if !isOn && asksFirst { confirming = true } else { device.set(control.id, on: !isOn) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.bold))
                Text(control.label)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Circle()
                    .fill(isOn ? Color.green : Color.primary.opacity(0.2))
                    .frame(width: 8, height: 8)
                    .shadow(color: isOn ? .green : .clear, radius: 3)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .foregroundStyle(isOn ? Color.black : Color.primary)
            .background(isOn ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(PressStyle(cornerRadius: 8))
        .accessibilityLabel(control.label)
        .accessibilityValue(isOn ? "On" : "Off")
        .confirmationDialog("Turn on \(control.label)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Turn on") { device.set(control.id, on: true) }
        } message: {
            Text("Check what's plugged in first: phantom power can damage some microphones and makes a loud pop.")
        }
    }
}

/// Adjustable settings as knobs.
struct ControlKnobs: View {
    let device: Device
    let controls: [ControlDescriptor]

    var body: some View {
        let knobs = controls.compactMap { control -> (ControlDescriptor, ParameterSpec)? in
            if case .parameter(let spec) = control.kind { return (control, spec) }
            return nil
        }
        if !knobs.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 12) {
                ForEach(knobs.indices, id: \.self) { i in
                    KnobView(device: device, control: knobs[i].0, spec: knobs[i].1)
                }
            }
        }
    }
}

/// Settings with a few options (mode, slope, detector) as labelled menus.
struct ControlChoices: View {
    let device: Device
    let controls: [ControlDescriptor]

    var body: some View {
        let choices = controls.filter { if case .choice = $0.kind { return true } else { return false } }
        if !choices.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(choices) { ChoiceChip(device: device, control: $0) }
            }
        }
    }
}

struct ChoiceChip: View {
    let device: Device
    let control: ControlDescriptor

    var body: some View {
        let options: [String] = { if case .choice(let o) = control.kind { return o } else { return [] } }()
        let current: Int? = { if case .number(let i)? = device.control(control.id).value { return i } else { return nil } }()
        Menu {
            Picker(control.label, selection: Binding<Int>(
                get: { current ?? -1 },
                set: { device.perform(control.id, .number($0)) }
            )) {
                ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(control.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack {
                    Text(current.flatMap { options[safe: $0] } ?? "–")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .foregroundStyle(Color.primary)
    }
}

// MARK: - Input

/// The input meter, so gain can be set by eye (the gain knob is in the panel).
struct InputMeterView: View {
    let meter: MeterState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Input level").font(.caption.weight(.semibold))
            LevelBar(meter: meter).frame(height: 16)
            Text("Aim for the peaks to reach the yellow, not the red.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// A horizontal input meter: green, yellow over −18 dBFS, red over −6.
struct LevelBar: View {
    let meter: MeterState

    var body: some View {
        GeometryReader { geo in
            let level = meter.reading.input ?? 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(LinearGradient(stops: [
                        .init(color: .green, location: 0),
                        .init(color: .green, location: 0.65),
                        .init(color: .yellow, location: 0.75),
                        .init(color: .red, location: 0.92)
                    ], startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: geo.size.width * min(1, max(0, level)))
                    }
                    .animation(.linear(duration: 0.08), value: level)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Filters

/// Low-cut and high-cut as a curve: drag a corner left or right to move it.
struct FilterGraphView: View {
    let device: Device
    let layout: FilterLayout
    let controls: [ControlDescriptor]
    var onGrab: () -> Void = {}

    @State private var dragging: FilterLayout.Side?

    private static let bottom = -30.0

    private func spec(_ id: ControlID) -> ParameterSpec? {
        guard let control = controls.first(where: { $0.id == id }), case .parameter(let spec) = control.kind else { return nil }
        return spec
    }

    private func filter(_ side: FilterLayout.Side) -> FilterLayout.Filter? {
        side == .low ? layout.lowCut : layout.highCut
    }

    private func frequency(_ side: FilterLayout.Side) -> Double? {
        guard let f = filter(side), let spec = spec(f.frequency) else { return nil }
        return spec.value(at: device.control(f.frequency).value?.level ?? (side == .low ? 0 : 1))
    }

    private func isOn(_ side: FilterLayout.Side) -> Bool {
        guard let f = filter(side) else { return false }
        guard let on = f.on else { return true }
        return device.control(on).value?.isOn ?? false
    }

    private func slope(_ side: FilterLayout.Side) -> Double {
        guard let id = filter(side)?.slope, let control = controls.first(where: { $0.id == id }) else { return 12 }
        switch control.kind {
        case .choice(let options):
            if case .number(let i)? = device.control(id).value, let text = options[safe: i] { return FilterLayout.slope(fromOption: text) }
        case .parameter(let spec):
            if let p = device.control(id).value?.level { return spec.value(at: p) }
        default:
            break
        }
        return 12
    }

    private var sides: [FilterLayout.Side] {
        [layout.lowCut != nil ? .low : nil, layout.highCut != nil ? .high : nil].compactMap { $0 }
    }

    private func gain(at f: Double) -> Double {
        sides.reduce(0.0) { total, side in
            guard isOn(side), let corner = frequency(side) else { return total }
            return total + FilterLayout.response(side: side, cutoff: corner, slope: slope(side), at: f)
        }
    }

    private func y(_ db: Double, _ size: CGSize) -> CGFloat {
        let top = size.height * 0.18
        return top + CGFloat(min(0, max(Self.bottom, db)) / Self.bottom) * (size.height - top - 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    Canvas { context, size in draw(context, size) }
                    ForEach(sides, id: \.self) { side in
                        if let f = frequency(side) {
                            let x = EQMath.position(frequency: f) * size.width
                            Circle()
                                .fill(dragging == side ? Color.accentColor : (isOn(side) ? Color.cyan : Color.gray))
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                .frame(width: dragging == side ? 28 : 22, height: dragging == side ? 28 : 22)
                                .position(x: x, y: y(gain(at: f), size))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(drag(size))
            }
            .frame(height: 150)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Filter curve")
            .accessibilityValue(readout)
            Text(readout)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var readout: String {
        let parts = sides.compactMap { side -> String? in
            guard let f = frequency(side) else { return nil }
            let name = side == .low ? "Low-cut" : "High-cut"
            let hz = f >= 1000 ? String(format: "%.1f kHz", f / 1000) : String(format: "%.0f Hz", f)
            return isOn(side) ? "\(name) \(hz) · \(Int(slope(side))) dB/oct" : "\(name) off"
        }
        return parts.isEmpty ? "Touch and hold a corner, then drag to move the filter." : parts.joined(separator: "   ")
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        var grid = Path()
        for hz in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
            let x = EQMath.position(frequency: hz) * size.width
            grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        for db in [0.0, -12, -24] {
            grid.move(to: CGPoint(x: 0, y: y(db, size))); grid.addLine(to: CGPoint(x: size.width, y: y(db, size)))
        }
        context.stroke(grid, with: .color(.white.opacity(0.1)), lineWidth: 1)
        for (hz, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
            context.draw(Text(label).font(.caption2).foregroundColor(.white.opacity(0.5)),
                         at: CGPoint(x: EQMath.position(frequency: hz) * size.width + 12, y: size.height - 8))
        }
        var curve = Path()
        for (i, f) in EQMath.frequencies(count: max(64, Int(size.width / 3))).enumerated() {
            let p = CGPoint(x: EQMath.position(frequency: f) * size.width, y: y(gain(at: f), size))
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
        }
        var fill = curve
        fill.addLine(to: CGPoint(x: size.width, y: size.height))
        fill.addLine(to: CGPoint(x: 0, y: size.height))
        fill.closeSubpath()
        context.fill(fill, with: .color(.cyan.opacity(0.15)))
        context.stroke(curve, with: .color(.cyan), lineWidth: 2)
    }

    private func drag(_ size: CGSize) -> some Gesture {
        HoldDrag.gesture(onChanged: { drag in
                guard size.width > 0 else { return }
                if dragging == nil {
                    // The nearer corner; with only one filter, that one.
                    dragging = sides.min { a, b in
                        let xa = frequency(a).map { EQMath.position(frequency: $0) * size.width } ?? .infinity
                        let xb = frequency(b).map { EQMath.position(frequency: $0) * size.width } ?? .infinity
                        return abs(xa - drag.startLocation.x) < abs(xb - drag.startLocation.x)
                    }
                    if let side = dragging, let id = filter(side)?.frequency { device.touch(id, true) }
                    onGrab()
                }
                guard let side = dragging, let id = filter(side)?.frequency, let spec = spec(id) else { return }
                let hz = EQMath.frequency(position: Double(drag.location.x / size.width))
                device.setLevel(id, spec.position(for: hz))
            }, onEnded: {
                if let side = dragging, let id = filter(side)?.frequency { device.touch(id, false) }
                dragging = nil
            })
    }
}

// MARK: - Pan and sends

/// Pan as a bar that fills from the centre, and the sends as a row of small faders.
struct MixView: View {
    let device: Device
    let layout: MixLayout
    let controls: [ControlDescriptor]

    private func control(_ id: ControlID) -> ControlDescriptor? { controls.first { $0.id == id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let pan = layout.pan.flatMap(control), case .parameter(let spec) = pan.kind {
                PanBar(device: device, control: pan, spec: spec)
            }
            let sends = layout.sends.compactMap(control)
            if !sends.isEmpty {
                Text("Sends").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(sends) { SendFader(device: device, control: $0) }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.visible)
            }
        }
    }
}

struct PanBar: View {
    let device: Device
    let control: ControlDescriptor
    let spec: ParameterSpec

    @State private var touching = false

    private var centre: Double { spec.min < 0 && spec.max > 0 ? spec.position(for: 0) : 0.5 }

    private func text(_ position: Double) -> String {
        guard spec.min < 0 && spec.max > 0 else { return spec.text(at: position) }
        let v = spec.value(at: position)
        if abs(v) < 0.5 { return "C" }
        return v < 0 ? "L\(Int(-v.rounded()))" : "R\(Int(v.rounded()))"
    }

    var body: some View {
        let position = device.control(control.id).value?.level
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(control.label).font(.caption.weight(.semibold))
                Spacer()
                Text(position.map(text) ?? "–").font(.caption.monospacedDigit().weight(.semibold))
            }
            GeometryReader { geo in
                let w = geo.size.width
                let p = position ?? centre
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Rectangle()
                        .fill(touching ? Color.yellow : Color.accentColor)
                        .frame(width: abs(p - centre) * w, height: geo.size.height)
                        .offset(x: min(p, centre) * w)
                    Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 2).offset(x: centre * w - 1)
                    Circle()
                        .fill(Color.white)
                        .shadow(radius: 2)
                        .frame(width: 26, height: 26)
                        .offset(x: p * w - 13)
                }
                .clipShape(Capsule())
                .overlay(alignment: .leading) {
                    HStack {
                        Text("L"); Spacer(); Text("R")
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    HoldDrag.gesture(onChanged: { drag in
                            guard w > 0 else { return }
                            if !touching { touching = true; device.touch(control.id, true) }
                            var value = min(1, max(0, Double(drag.location.x / w)))
                            if abs(value - centre) < 0.025 { value = centre } // a little detent in the middle
                            device.setLevel(control.id, value)
                        }, onEnded: {
                            touching = false
                            device.touch(control.id, false)
                        })
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded { device.perform(control.id, .level(centre)) })
            }
            .frame(height: 28)
            Text("Double-tap to centre.").font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(control.label)
        .accessibilityValue(position.map(text) ?? "unknown")
        .accessibilityAdjustableAction { direction in
            let now = position ?? centre
            device.perform(control.id, .level(min(1, max(0, now + (direction == .increment ? 0.05 : -0.05)))))
        }
    }
}

/// A send as a small vertical fader, with its level above and its bus below.
struct SendFader: View {
    let device: Device
    let control: ControlDescriptor

    @State private var start: Double?

    private var unit: LevelUnit {
        if case .fader(let unit) = control.kind { return unit }
        return .percent
    }

    private func text(_ position: Double) -> String {
        if case .parameter(let spec) = control.kind { return spec.text(at: position) }
        return unit == .decibels ? AudioTaper.text(position: position) : "\(Int((position * 100).rounded()))%"
    }

    /// Faders are a position; a send that's a parameter (some consoles) maps the same way.
    private var position: Double? { device.control(control.id).value?.level }

    var body: some View {
        VStack(spacing: 4) {
            Text(position.map(text) ?? "–")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(start != nil ? Color.yellow : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            GeometryReader { geo in
                let h = geo.size.height
                let p = position ?? 0
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.primary.opacity(0.1)).frame(width: 8)
                    Capsule()
                        .fill(start != nil ? Color.yellow : Color.accentColor)
                        .frame(width: 8, height: max(8, p * h))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(white: 0.85))
                        .overlay(Rectangle().fill(Color.black.opacity(0.5)).frame(height: 2))
                        .frame(width: 34, height: 18)
                        .shadow(radius: 1, y: 1)
                        .offset(y: -(p * (h - 18)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .contentShape(Rectangle())
                .gesture(
                    HoldDrag.gesture(onChanged: { drag in
                            guard h > 0 else { return }
                            if start == nil {
                                start = p
                                device.touch(control.id, true)
                            }
                            // Relative, like a real fader: the cap doesn't jump to your finger.
                            let value = (start ?? 0) - Double(drag.translation.height / (h - 18))
                            device.setLevel(control.id, min(1, max(0, value)))
                        }, onEnded: {
                            start = nil
                            device.touch(control.id, false)
                        })
                )
            }
            .frame(width: 44, height: 140)
            Text(MixLayout.shortName(control.label))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 52)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(control.label)
        .accessibilityValue(position.map(text) ?? "unknown")
        .accessibilityAdjustableAction { direction in
            let now = position ?? 0
            device.perform(control.id, .level(min(1, max(0, now + (direction == .increment ? 0.03 : -0.03)))))
        }
    }
}

// MARK: - EQ bands

/// Under the EQ curve: pick a band, then its type, frequency, gain and width as knobs.
struct EQBandEditor: View {
    let device: Device
    let layout: EQLayout
    let controls: [ControlDescriptor]
    @Binding var selected: Int?

    /// Every control the curve and this editor draw.
    static func controls(of layout: EQLayout) -> Set<ControlID> {
        Set(layout.bands.flatMap { [$0.frequency, $0.gain, $0.q, $0.type].compactMap { $0 } })
    }

    private func control(_ id: ControlID?) -> ControlDescriptor? {
        id.flatMap { id in controls.first { $0.id == id } }
    }

    var body: some View {
        let index = selected.flatMap { layout.bands.indices.contains($0) ? $0 : nil } ?? 0
        let band = layout.bands[index]
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(layout.bands.indices, id: \.self) { i in
                    Button {
                        selected = i
                    } label: {
                        Text(layout.bands[i].label)
                            .font(.subheadline.weight(.bold))
                            .frame(minWidth: 40, minHeight: 36)
                            .padding(.horizontal, 6)
                            .foregroundStyle(i == index ? Color.black : Color.primary)
                            .background(i == index ? Color.orange : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(PressStyle(cornerRadius: 8))
                    .accessibilityLabel("Band \(layout.bands[i].label)")
                    .accessibilityAddTraits(i == index ? .isSelected : [])
                }
            }
            if let type = control(band.type), case .choice(let options) = type.kind {
                Picker(type.label, selection: Binding<Int>(
                    get: { if case .number(let i)? = device.control(type.id).value { return i } else { return -1 } },
                    set: { device.perform(type.id, .number($0)) }
                )) {
                    ForEach(options.indices, id: \.self) { Text(options[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            HStack(alignment: .top, spacing: 16) {
                ForEach([band.frequency, band.gain, band.q].compactMap(control)) { knob in
                    switch knob.kind {
                    case .parameter(let spec):
                        KnobView(device: device, control: knob, spec: spec, title: Self.shortLabel(knob.label))
                    case .choice:
                        ChoiceChip(device: device, control: knob).frame(maxWidth: 140)
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }

    /// "Band 2 frequency" → "Frequency", "Low gain" → "Gain".
    static func shortLabel(_ label: String) -> String {
        let last = label.split(separator: " ").last.map(String.init) ?? label
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

// MARK: - Overview

/// The signal path at a glance: one tile per section, lit when it's on. Tap to jump to it.
struct ProcessingChainView: View {
    let device: Device
    let sections: [ControlSection]
    /// The section the knob panel is on.
    var focused: String? = nil
    let jump: (String) -> Void

    private func onSwitch(_ section: ControlSection) -> ControlID? {
        section.controls.first { control in
            guard case .toggle = control.kind else { return false }
            let label = control.label.lowercased()
            return label.hasSuffix(" on") && !label.contains("phantom")
        }?.id
    }

    private func symbol(_ section: ControlSection) -> String {
        if section.eq != nil { return "waveform.path" }
        if let dynamics = DynamicsLayout(section: section) {
            return dynamics.kind == .gate ? "door.left.hand.open" : "arrow.down.right.and.arrow.up.left"
        }
        if FilterLayout(section: section) != nil && !["input", "preamp"].contains(section.id) { return "line.diagonal" }
        if MixLayout(section: section) != nil { return "dial.medium" }
        return "slider.horizontal.below.rectangle"
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                    if i > 0 {
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    let on = onSwitch(section).map { device.control($0).value?.isOn ?? false }
                    Button { jump(section.id) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: symbol(section)).font(.title3)
                            Text(section.title).font(.caption2.weight(.semibold)).lineLimit(1)
                            Circle()
                                .fill(on == true ? Color.green : Color.primary.opacity(on == nil ? 0 : 0.2))
                                .frame(width: 6, height: 6)
                        }
                        .frame(width: 78, height: 70)
                        .background(Color.primary.opacity(on == false ? 0.04 : 0.1), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(focused == section.id ? Color.accentColor : .clear, lineWidth: 2))
                        .opacity(on == false ? 0.6 : 1)
                    }
                    .buttonStyle(PressStyle(cornerRadius: 10))
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel(section.title)
                    .accessibilityValue(on == nil ? "" : (on == true ? "On" : "Off"))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Press and hold, then drag

/// Processing controls sit in scrolling lists. To keep a swipe from moving
/// them, they only take hold after a short press (with a light tap of
/// haptic feedback); a finger that moves first scrolls the list instead.
enum HoldDrag {
    static let delay = 0.15

    static func gesture(onChanged: @escaping (DragGesture.Value) -> Void,
                        onEnded: @escaping () -> Void) -> some Gesture {
        LongPressGesture(minimumDuration: delay, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                switch value {
                case .second(true, nil):
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                case .second(true, let drag?):
                    onChanged(drag)
                default:
                    break
                }
            }
            .onEnded { _ in onEnded() }
    }
}
