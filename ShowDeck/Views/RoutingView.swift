import ShowKit
import SwiftUI

/// A mixer's routing, laid out like its own firmware's routing screens: the
/// console's tab names along the top, then each destination and what feeds it.
///
/// Patching is locked when the screen opens: repatching during a show is the
/// fastest way to lose a vocal, so it takes a deliberate unlock first.
struct RoutingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @Environment(\.openPaywall) private var openPaywall
    let device: Device
    @State private var pageID: String?
    @State private var unlocked = false
    @State private var filter = ""

    private var layout: RoutingLayout { device.routing }

    private var page: RoutingPage? {
        pageID.flatMap { layout.page($0) } ?? layout.pages.first
    }

    var body: some View {
        VStack(spacing: 0) {
            if layout.pages.count > 1 {
                tabs
                Divider()
            }
            if let page {
                list(page)
            } else {
                ContentUnavailableView {
                    Label("No remote routing", systemImage: "arrow.triangle.branch")
                } description: {
                    Text(layout.note ?? "This console's routing isn't available remotely.")
                }
            }
        }
        .navigationTitle("Routing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            if page != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if store.isPro { unlocked.toggle() } else { openPaywall() }
                    } label: {
                        Label(unlocked ? "Lock" : "Unlock", systemImage: unlocked ? "lock.open.fill" : "lock.fill")
                            .labelStyle(.titleAndIcon)
                    }
                    .tint(unlocked ? .orange : nil)
                }
            }
        }
        .onAppear { read() }
        .onChange(of: page?.id) { read() }
        .onChange(of: device.isLive) { if device.isLive { read() } }
    }

    private func read() {
        guard let page, device.isLive else { return }
        device.openRouting(page.id)
    }

    /// The firmware's tabs, in its order.
    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(layout.pages) { tab in
                        let selected = tab.id == page?.id
                        Button {
                            pageID = tab.id
                            filter = ""
                        } label: {
                            Label(tab.title, systemImage: tab.symbol)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .id(tab.id)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .onChange(of: page?.id) { if let id = page?.id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
        }
    }

    private func rows(_ section: RoutingSection) -> [RoutingRow] {
        let text = filter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return section.rows }
        return section.rows.filter { $0.label.localizedCaseInsensitiveContains(text) }
    }

    private func list(_ page: RoutingPage) -> some View {
        let rowCount = page.sections.reduce(0) { $0 + $1.rows.count }
        return List {
            Section {
                if let note = layout.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if let note = page.note {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if !device.isLive {
                    Label("Connect to read and change the patch.", systemImage: "bolt.horizontal.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if !store.isPro {
                    ProLockNote(text: "View only. Repatching from the app is part of Pro.")
                } else if !unlocked {
                    Label("Locked. Tap Unlock to repatch; changes go to the console at once.", systemImage: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(page.sections) { section in
                let shown = rows(section)
                if !shown.isEmpty {
                    Section {
                        ForEach(shown) { row in
                            RoutingRowView(device: device, row: row, editable: unlocked && device.isLive && !row.readOnly)
                        }
                    } header: {
                        Text(section.title)
                    } footer: {
                        if let note = section.note { Text(note) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .modifier(SearchIfLong(filter: $filter, isLong: rowCount > 24))
    }
}

/// Long pages (a Wing's 48 AES50 outputs) get a search field.
private struct SearchIfLong: ViewModifier {
    @Binding var filter: String
    let isLong: Bool

    func body(content: Content) -> some View {
        if isLong {
            content.searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find a destination")
        } else {
            content
        }
    }
}

/// A destination and its source pickers.
struct RoutingRowView: View {
    let device: Device
    let row: RoutingRow
    let editable: Bool

    private func index(_ control: ControlDescriptor) -> Int? {
        if case .number(let i)? = device.control(control.id).value { return i }
        return nil
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                label
                Spacer(minLength: 8)
                pickers.frame(maxWidth: 420)
            }
            VStack(alignment: .leading, spacing: 6) {
                label
                pickers
            }
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(row.label)
                .font(.body.weight(.medium))
                .lineLimit(1)
            if row.readOnly {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Read only")
            }
        }
        .fixedSize()
    }

    private var pickers: some View {
        HStack(spacing: 6) {
            ForEach(row.controls.indices, id: \.self) { position in
                let control = row.controls[position]
                // A group-then-number row offers only the numbers the group has.
                let limit = position == 1 ? row.numberCount(forGroup: index(row.controls[0])) : nil
                RouteChip(device: device, control: control, limit: limit, editable: editable)
                    .frame(minWidth: position == 1 && row.counts != nil ? 64 : 110)
            }
        }
    }
}

/// One source picker. Long lists are split into the console's groups
/// ("AES50-A", "MixBus", "Ch") as submenus, the way the desks group them.
struct RouteChip: View {
    let device: Device
    let control: ControlDescriptor
    /// Offer only the first `limit` options.
    var limit: Int? = nil
    let editable: Bool

    private var options: [String] {
        guard case .choice(let all) = control.kind else { return [] }
        return Array(all.prefix(limit ?? all.count))
    }

    private var current: Int? {
        if case .number(let i)? = device.control(control.id).value { return i }
        return nil
    }

    /// What the chip shows: the option, else the console's own name for it.
    private var text: String {
        guard case .choice(let all) = control.kind else { return "–" }
        if let current, all.indices.contains(current) { return all[current] }
        return device.info[control.id.rawValue] ?? "–"
    }

    var body: some View {
        Menu {
            let groups = RouteChip.groups(options)
            if limit == 0 {
                Text("Nothing to pick in this group")
            }
            ForEach(groups.indices, id: \.self) { g in
                let group = groups[g]
                if group.indices.count == 1 || groups.count == 1 {
                    ForEach(group.indices, id: \.self) { option($0) }
                } else {
                    Menu(group.name) {
                        ForEach(group.indices, id: \.self) { option($0) }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(text)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                if editable {
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(editable ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(Color.primary)
        }
        .disabled(!editable)
        .accessibilityLabel("\(control.label): \(text)")
    }

    private func option(_ i: Int) -> some View {
        Button {
            device.choose(control.id, i)
        } label: {
            if i == current {
                Label(options[i], systemImage: "checkmark")
            } else {
                Text(options[i])
            }
        }
    }

    /// Splits options into runs that share a name before their number:
    /// "Local 1", "Local 2" -> "Local"; "AES50-A 1-8" -> "AES50-A". Short lists stay whole.
    struct OptionGroup {
        let name: String
        var indices: [Int]
    }

    static func groups(_ options: [String]) -> [OptionGroup] {
        guard options.count > 20 else { return [OptionGroup(name: "", indices: Array(options.indices))] }
        var result: [OptionGroup] = []
        for (i, option) in options.enumerated() {
            let words = option.split(separator: " ")
            var name = option
            if words.count > 1, let last = words.last, last.contains(where: \.isNumber) {
                name = words.dropLast().joined(separator: " ")
            }
            if let lastGroup = result.last, lastGroup.name == name {
                result[result.count - 1].indices.append(i)
            } else {
                result.append(OptionGroup(name: name, indices: [i]))
            }
        }
        return result
    }
}
