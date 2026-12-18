import Foundation

/// A console's routing (patching) screens, laid out the way its own firmware
/// lays them out: the X32's Home / Out 1-16 / Aux Out … tabs, the Wing's
/// input connections and output groups, a CL's output patch.
///
/// Every row is a destination (a channel, an output socket) and the controls
/// that pick what feeds it. The controls are ordinary `.choice` controls, so
/// their values travel through `Device` like any other; they're read when the
/// page opens (`Device.openRouting`), not on connect.
public struct RoutingPage: Identifiable, Equatable, Sendable {
    public let id: String
    /// The firmware's own name for the screen or tab.
    public let title: String
    /// An SF Symbol for the tab.
    public let symbol: String
    /// How the console's own screen works, in a sentence.
    public let note: String?
    public let sections: [RoutingSection]

    public init(id: String, title: String, symbol: String = "arrow.triangle.branch", note: String? = nil, sections: [RoutingSection]) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.note = note
        self.sections = sections
    }

    public var controls: [ControlDescriptor] { sections.flatMap { $0.rows.flatMap(\.controls) } }
}

public struct RoutingSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let note: String?
    public let rows: [RoutingRow]

    public init(id: String, title: String, note: String? = nil, rows: [RoutingRow]) {
        self.id = id
        self.title = title
        self.note = note
        self.rows = rows
    }
}

/// One destination and what feeds it.
public struct RoutingRow: Identifiable, Equatable, Sendable {
    public let id: String
    /// The destination, as the console names it: "Inputs 1-8", "Out 3", "Ch 12".
    public let label: String
    /// What picks the source, in the order the console shows them: one list
    /// (X32), or a group then a number (Wing), maybe then a tap point.
    public let controls: [ControlDescriptor]
    /// For a group-then-number row: how many numbers each group option has,
    /// so the number list can be cut to fit (0 for none, as for OFF).
    public let counts: [Int]?
    /// The console reports this patch but won't take changes to it remotely.
    public let readOnly: Bool

    public init(id: String, label: String, controls: [ControlDescriptor], counts: [Int]? = nil, readOnly: Bool = false) {
        self.id = id
        self.label = label
        self.controls = controls
        self.counts = counts
        self.readOnly = readOnly
    }

    /// How many of the number control's options to offer when the group
    /// control has option `group` selected. nil when the row isn't group-then-number.
    public func numberCount(forGroup group: Int?) -> Int? {
        guard let counts, controls.count >= 2, case .choice(let numbers) = controls[1].kind else { return nil }
        guard let group, counts.indices.contains(group) else { return numbers.count }
        return min(numbers.count, counts[group])
    }
}

/// What a console offers for routing: pages, or a reason there are none.
public struct RoutingLayout: Equatable, Sendable {
    public let pages: [RoutingPage]
    /// Shown above the pages, or alone when there are none (e.g. "patching on
    /// the Qu is done at the desk; its MIDI protocol doesn't carry it").
    public let note: String?

    public init(pages: [RoutingPage] = [], note: String? = nil) {
        self.pages = pages
        self.note = note
    }

    public static let none = RoutingLayout()

    public var isEmpty: Bool { pages.isEmpty && note == nil }

    public func page(_ id: String) -> RoutingPage? { pages.first { $0.id == id } }
}

/// Builders shared by drivers.
enum RoutingLists {
    /// "Local 1-8", "Local 9-16", … for `count` channels in blocks of `size`.
    static func blocks(_ name: String, count: Int, size: Int = 8) -> [String] {
        stride(from: 1, through: count, by: size).map { "\(name) \($0)-\(min(count, $0 + size - 1))" }
    }

    /// "Ch 1" … "Ch n".
    static func numbered(_ name: String, _ count: Int, from start: Int = 1) -> [String] {
        (start..<(start + count)).map { "\(name) \($0)" }
    }
}
