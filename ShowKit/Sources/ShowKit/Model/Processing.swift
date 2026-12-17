import Foundation

/// A section's low-cut (high-pass) and high-cut (low-pass) filters, read from
/// its controls' labels, so they can be drawn as a curve with corners to drag.
///
/// Like `DynamicsLayout`, drivers don't describe this: "High-pass frequency",
/// "Low-cut on", "Low-cut slope (dB/oct)", "HPF", or a plain "Frequency" in a
/// section titled "High-pass" are all found.
public struct FilterLayout: Equatable, Sendable {
    public struct Filter: Equatable, Sendable {
        public var on: ControlID?
        public var frequency: ControlID
        /// A `.choice` of slopes in dB/octave ("6", "12", "24"), or a `.parameter`.
        public var slope: ControlID?
    }

    public enum Side: Hashable, Sendable { case low, high }

    public var lowCut: Filter?
    public var highCut: Filter?

    /// The controls drawn on the graph; on switches and slopes stay as buttons.
    public var handled: Set<ControlID> {
        Set([lowCut?.frequency, highCut?.frequency].compactMap { $0 })
    }

    /// nil when the section has no filter frequency to draw.
    public init?(section: ControlSection) {
        guard section.eq == nil else { return nil }
        let context = (section.title + " " + section.id).lowercased()
        var found: [Side: (on: ControlID?, frequency: ControlID?, slope: ControlID?)] = [:]
        for control in section.controls {
            let label = control.label.lowercased()
            guard let side = Self.side(label) ?? (Self.isGeneric(label) ? Self.side(context) : nil) else { continue }
            var entry = found[side] ?? (nil, nil, nil)
            switch control.kind {
            case .toggle:
                entry.on = entry.on ?? control.id
            case .choice:
                if label.contains("slope") || label.contains("db/oct") { entry.slope = entry.slope ?? control.id }
            case .parameter(let spec):
                if label.contains("slope") {
                    entry.slope = entry.slope ?? control.id
                } else if spec.unit == "Hz" || label.contains("freq") {
                    entry.frequency = entry.frequency ?? control.id
                }
            default:
                break
            }
            found[side] = entry
        }
        if let low = found[.low], let frequency = low.frequency {
            lowCut = Filter(on: low.on, frequency: frequency, slope: low.slope)
        }
        if let high = found[.high], let frequency = high.frequency {
            highCut = Filter(on: high.on, frequency: frequency, slope: high.slope)
        }
        guard lowCut != nil || highCut != nil else { return nil }
    }

    static func side(_ text: String) -> Side? {
        let low = ["low-cut", "low cut", "lowcut", "lo cut", "locut", "high-pass", "high pass", "highpass", "hpf"]
        let high = ["high-cut", "high cut", "highcut", "hi cut", "hicut", "low-pass", "low pass", "lowpass", "lpf"]
        if low.contains(where: { text.contains($0) }) { return .low }
        if high.contains(where: { text.contains($0) }) { return .high }
        return nil
    }

    /// A label that only makes sense with its section's title ("Frequency", "On").
    static func isGeneric(_ label: String) -> Bool {
        ["frequency", "freq", "on", "slope", "filter on"].contains(label) || label.hasPrefix("slope")
    }

    /// "12" → 12, "24 dB/oct" → 24; 12 when it can't tell.
    public static func slope(fromOption text: String) -> Double {
        let head = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber || $0 == "." }
        return Double(head) ?? 12
    }

    /// A filter's gain in dB at `frequency`: a Butterworth response of the
    /// order its slope implies (6 dB/octave per order).
    public static func response(side: Side, cutoff: Double, slope: Double, at frequency: Double) -> Double {
        let order = max(1, slope / 6)
        let ratio = side == .low ? cutoff / max(frequency, 1) : frequency / max(cutoff, 1)
        return -10 * log10(1 + pow(ratio, 2 * order))
    }
}

/// A section's pan and sends, so they can be drawn as a pan bar and a row of
/// small faders.
public struct MixLayout: Equatable, Sendable {
    public var pan: ControlID?
    public var sends: [ControlID] = []

    public var handled: Set<ControlID> {
        Set(sends + [pan].compactMap { $0 })
    }

    /// nil when the section has no pan and no sends.
    public init?(section: ControlSection) {
        guard section.eq == nil else { return nil }
        for control in section.controls {
            let label = control.label.lowercased()
            switch control.kind {
            case .parameter:
                if pan == nil, label == "pan" || label.hasPrefix("pan ") || label == "balance" {
                    pan = control.id
                } else if label.hasPrefix("send") {
                    sends.append(control.id)
                }
            case .fader:
                sends.append(control.id)
            default:
                break
            }
        }
        guard pan != nil || !sends.isEmpty else { return nil }
    }

    /// "Send to bus 3" → "Bus 3", "Send to mix 2" → "Mix 2", "Aux 4" stays.
    public static func shortName(_ label: String) -> String {
        var name = label
        for prefix in ["Send to ", "Send ", "send to ", "send "] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
            break
        }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
