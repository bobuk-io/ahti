import AhtiCore
import BobukCore
import BobukUI
import SwiftUI

extension ProcessFailure {
    var text: String { L("macOS gave no list of processes (error \(code)).") }
}

extension ProcessOrder {
    /// The name of its column.
    var title: String { switch self { case .cpu: L("CPU"); case .rss: L("RSS") } }
    var help: String { switch self { case .cpu: L("Sort by CPU, highest first"); case .rss: L("Sort by resident memory (RSS), highest first") } }
}

/// What the processes of this Mac take right now: name, number, processor and resident memory. Only to look at.
struct ProcessesView: View {
    let monitor: ProcessMonitor
    /// The table and its rows: a scroll bar that takes a place of its own makes the rows narrower.
    @State private var widths = (table: CGFloat.zero, rows: CGFloat.zero)
    @Environment(\.tokens) private var tokens

    var body: some View {
        let shown = monitor.shown
        VStack(spacing: 0) {
            ProcessHeader(monitor: monitor, count: monitor.list == nil ? nil : shown.count, gutter: max(0, widths.table - widths.rows))
            tokens.lineColor.frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(shown) { ProcessRow(process: $0) } }.padding(.horizontal, 8).padding(.vertical, 4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.rows = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.table = $0 }
            .overlay { if monitor.list == nil || shown.isEmpty { empty } }
            .frame(maxHeight: .infinity)
            tokens.lineColor.frame(height: 1)
            ProcessNotes(partial: (monitor.list ?? []).count(where: \.isPartial))
        }
        // As for the hints of the window: without it the notes ask for the height they would need with no width at all.
        .frame(minWidth: 600)
    }

    @ViewBuilder private var empty: some View {
        if let failure = monitor.failure {
            ContentUnavailableView { Label(L("No measurement"), systemImage: "exclamationmark.triangle") } description: { Text("\(failure.text) \(L("The old numbers are hidden. Ahti tries again in about two seconds."))").scaledFont(size: 12) }
        } else if monitor.list == nil {
            VStack(spacing: 8) { ProgressView(); Text(L("Reading the processes…")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor) }
        } else { ContentUnavailableView(L("No process has such a name"), systemImage: "magnifyingglass") }
    }
}

/// The columns, the same in the header and in the rows.
private struct ProcessColumns<Name: View, Number: View, CPU: View, RSS: View>: View {
    @ViewBuilder let name: Name
    @ViewBuilder let number: Number
    @ViewBuilder let cpu: CPU
    @ViewBuilder let rss: RSS
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        HStack(spacing: 12) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            number.frame(width: 56 * scale, alignment: .trailing)
            cpu.frame(width: 96 * scale, alignment: .trailing)
            rss.frame(width: 96 * scale, alignment: .trailing)
        }
        .lineLimit(1)
    }
}

struct ProcessHeader: View {
    let monitor: ProcessMonitor
    /// Nil while there is no list: that is not the same as none.
    let count: Int?
    /// What the scroll bar takes from the rows.
    var gutter: CGFloat = 0
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                PickerSearchField(text: Binding(get: { monitor.query }, set: { monitor.query = $0 }), placeholder: L("Search by name"), accessibilityLabel: L("Search by name"), palette: tokens.pickerPalette()).frame(maxWidth: 320)
                Spacer(minLength: 0)
                Text(status).scaledFont(size: 12).monospacedDigit().foregroundStyle(tokens.mutedColor).multilineTextAlignment(.trailing)
            }
            ProcessColumns {
                MonoLabel(count.map { L("Processes · \($0)") } ?? L("Processes"), size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor)
            } number: {
                MonoLabel("PID", size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor)
            } cpu: { sort(.cpu) } rss: { sort(.rss) }
            .padding(.trailing, gutter)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sort(_ order: ProcessOrder) -> some View {
        let isOn = monitor.order == order
        return Button { monitor.order = order } label: {
            HStack(spacing: 4) { Text(order.title); if isOn { Image(systemName: "chevron.down").accessibilityHidden(true) } }
        }
        .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), prominent: isOn, height: 24))
        .help(order.help)
        .accessibilityLabel(order.help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The numbers never stand without their time.
    private var status: String {
        guard let date = monitor.date else { return monitor.failure == nil ? "" : L("No measurement") }
        let time = date.formatted(.dateTime.hour().minute().second().locale(L10n.speech.locale))
        return monitor.list?.contains { if case .percent = $0.cpu { true } else { false } } == true ? L("Measured at \(time)") : L("First measurement at \(time). CPU comes with the next one.")
    }
}

struct ProcessRow: View {
    let process: ProcessUsage
    @Environment(\.tokens) private var tokens

    var body: some View {
        ProcessColumns {
            Text(process.nameText).scaledFont(size: 13).truncationMode(.middle).foregroundStyle(process.name == nil ? tokens.mutedColor : tokens.inkColor)
        } number: {
            Text(verbatim: "\(process.id.pid)").foregroundStyle(tokens.mutedColor)
        } cpu: {
            Text(process.cpuText).foregroundStyle(isKnown ? tokens.inkColor : tokens.mutedColor)
        } rss: {
            Text(process.rssText).foregroundStyle(process.rss == nil ? tokens.mutedColor : tokens.inkColor)
        }
        .scaledFont(size: 12)
        .monospacedDigit()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .help(process.nameText)
        .accessibilityElement(children: .ignore)
        // Verbatim, or the number would get a comma.
        .accessibilityLabel(Text(verbatim: "\(process.nameText), PID \(process.id.pid), \(L("CPU")) \(process.cpuText), \(L("RSS")) \(process.rssText)"))
    }

    private var isKnown: Bool { if case .percent = process.cpu { true } else { false } }
}

/// What the numbers mean. Without it a sum of the column would look like the memory of the Mac.
struct ProcessNotes: View {
    /// How many processes macOS says little about.
    let partial: Int
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("CPU: 100% is one core that is busy all the time, so a process with several threads can show more."))
            Text(L("RSS is resident memory. Processes share a part of it, so these numbers do not add up to the memory in use."))
            if partial > 0 { Text(L(partial, "macOS does not show Ahti the numbers of %@ process. Mostly these are processes of the system and of other users.|macOS does not show Ahti the numbers of %@ processes. Mostly these are processes of the system and of other users.")) }
        }
        .scaledFont(size: 11).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}
