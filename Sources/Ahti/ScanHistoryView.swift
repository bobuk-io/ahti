import AhtiCore
import BobukCore
import BobukUI
import Observation
import SwiftUI

/// The finished scans on this Mac and the two that are compared. It knows nothing of the map, and nothing that goes to
/// an agent or to Jev reads it.
@MainActor @Observable final class WhatGrew {
    private let store: ScanHistory
    private let places: Places
    /// The newest first.
    private(set) var saved: [ScanHistory.Saved] = []
    /// The two on the screen: `before` is always the older one.
    private(set) var before: ScanHistory.Saved?
    private(set) var after: ScanHistory.Saved?
    private(set) var growth: Growth?
    /// Files that turned out to be no scans.
    private(set) var unreadable: Set<ScanHistory.Saved.ID> = []
    /// The history has been read at least once.
    private(set) var isKnown = false
    /// One sentence when something went wrong.
    private(set) var note: String?
    /// The person has chosen a pair; until then it is the two latest.
    private var chosen = false
    @ObservationIgnored private var work: Task<Void, Never>?

    init(places: Places, store: ScanHistory? = nil) { self.places = places; self.store = store ?? ScanHistory(folder: places.history) }

    var most: Int { store.most }
    var room: UInt64 { store.room }
    var bytes: UInt64 { saved.reduce(0) { $0 + $1.bytes } }

    /// One after another, so that a list never overtakes the change it shows.
    private func run(_ step: @escaping @MainActor () async -> Void) {
        let last = work
        work = Task { await last?.value; await step() }
    }
    /// Waits until everything asked for so far is done.
    func done() async { await work?.value }

    /// Keeps a finished scan. The map is on the screen by now and does not wait for it.
    func keep(_ scan: Scan) {
        let store = store, places = places
        run { [weak self] in
            let got: ScanHistory.Outcome? = await offMain(.utility) {
                guard var s = Snapshot(scan, places) else { return nil }
                s.look(for: store.things())
                return store.save(s)
            }
            guard let self else { return }
            switch got {
            case .saved?: note = nil
            case .tooBig(let n)?: note = L("This scan was not saved: its record takes \(Amount.size(n)), and the whole history may take \(Amount.size(store.room)). The earlier scans are still here.")
            case .failed(let why)?: note = L("This scan was not saved. \(why)")
            case nil: note = L("This scan was not saved: the home folder could not be read.")
            }
            await read()
        }
    }

    func refresh() { run { [weak self] in await self?.read() } }

    /// Any two, in any order.
    func choose(_ a: ScanHistory.Saved, _ b: ScanHistory.Saved) {
        guard a.id != b.id else { return }
        run { [weak self] in
            guard let self else { return }
            chosen = true
            note = nil
            (before, after) = a.date <= b.date ? (a, b) : (b, a)
            await read()
        }
    }

    func remove(_ one: ScanHistory.Saved) {
        let store = store
        run { [weak self] in
            let ok = await offMain { store.remove(one.id) || !store.list().contains { $0.id == one.id } }
            self?.note = ok ? nil : L("The scan could not be deleted.")
            await self?.read()
        }
    }
    func removeAll() {
        let store = store
        run { [weak self] in
            let ok = await offMain { store.removeAll() }
            self?.note = ok ? nil : L("Some scans could not be deleted.")
            await self?.read()
        }
    }

    private func read() async {
        let store = store, wanted = chosen ? [after, before].compactMap { $0 } : []
        let got = await offMain(.utility) {
            let list = store.list()
            var bad: Set<ScanHistory.Saved.ID> = []
            func pair(of some: [ScanHistory.Saved]) -> [(ScanHistory.Saved, Snapshot)] {
                var out: [(ScanHistory.Saved, Snapshot)] = []
                for one in some where out.count < 2 && !bad.contains(one.id) {
                    if let s = try? store.load(one.id) { out.append((one, s)) } else { bad.insert(one.id) }
                }
                return out
            }
            // A chosen scan that has been deleted or cannot be read leaves no pair.
            // The name tells which one it is: damage may have changed its size.
            let there = wanted.compactMap { w in list.first { $0.id == w.id } }
            var two = there.count == 2 ? pair(of: there) : []
            let keeps = two.count == 2
            if !keeps { two = pair(of: list) }
            return (list, bad, keeps, two.map(\.0), two.count == 2 ? Growth(from: two[1].1, to: two[0].1) : nil)
        }
        let keeps: Bool, pair: [ScanHistory.Saved], bad: Set<ScanHistory.Saved.ID>
        (saved, bad, keeps, pair, growth) = got
        unreadable = unreadable.union(bad).intersection(saved.map(\.id))
        if let broken = wanted.first(where: { bad.contains($0.id) }) { note = L("The scan of \(WhatGrewView.day(broken.date)) cannot be read. Choose another one.") }
        chosen = keeps
        if !keeps { (after, before) = pair.count == 2 ? (pair[0], pair[1]) : (nil, nil) }
        isKnown = true
    }
}

extension Model {
    /// The name on the map, for a thing that may be gone.
    func name(of path: String) -> String { named(Item(name: Rules.title(path), path: path, care: .unknown, bytes: 0)).name }
}

struct WhatGrewView: View {
    let model: Model
    let theme: ThemeStore
    @State private var asks: Ask?
    @State private var shows = false
    private enum Ask { case one(ScanHistory.Saved), all }

    private var history: WhatGrew { model.history }

    /// For the previews: the list of the saved scans is open.
    init(model: Model, theme: ThemeStore, shows: Bool = false) { self.model = model; self.theme = theme; _shows = State(initialValue: shows) }

    var body: some View {
        let tokens = theme.tokens
        VStack(spacing: 0) {
            if let growth = history.growth, let before = history.before, let after = history.after {
                head(before, after, growth, tokens)
                tokens.lineColor.frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        GrowthNotes(growth: growth)
                        list(growth)
                        scans(tokens)
                    }
                    .padding(16)
                }
            } else if history.isKnown {
                empty(tokens)
                if !history.saved.isEmpty { ScrollView { scans(tokens).padding(16) }.frame(maxHeight: 260) }
            } else { ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity) }
            if let note = history.note {
                tokens.lineColor.frame(height: 1)
                Text(note).scaledFont(size: 12).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        // As for the other texts of the app: without it they ask for the height they would need with no width at all.
        // The window is never narrower than this.
        .frame(minWidth: 520)
        .themedSurface(theme)
        .environment(\.tokens, tokens)
        .confirmationDialog(question, isPresented: Binding(get: { asks != nil }, set: { if !$0 { asks = nil } })) {
            Button(L("Delete"), role: .destructive) {
                switch asks { case .one(let s): history.remove(s); case .all: history.removeAll(); case nil: break }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(L("Only Ahti's own record goes. The folders it tells of stay as they are.")) }
    }

    private var question: String {
        switch asks { case .one(let s): L("Delete the scan of \(Self.day(s.date))?"); case .all: L("Delete all saved scans?"); case nil: "" }
    }

    static func day(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.speech.locale)) }

    // MARK: Which two

    private func head(_ before: ScanHistory.Saved, _ after: ScanHistory.Saved, _ growth: Growth, _ tokens: ThemeTokens) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                choice(before, L("Earlier scan"), beside: after)
                Image(systemName: "arrow.forward").scaledFont(size: 11).foregroundStyle(tokens.mutedColor).accessibilityHidden(true)
                choice(after, L("Later scan"), beside: before)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                total(L("Grew"), growth.sum(up: true), "+", tokens)
                total(L("Shrank"), growth.sum(up: false), "−", tokens)
                Spacer(minLength: 0)
            }
            Text(L("These are sizes on the disk. How much a removal would free is another number: the map shows it."))
                .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }

    private func choice(_ now: ScanHistory.Saved, _ label: String, beside other: ScanHistory.Saved) -> some View {
        Menu(Self.day(now.date)) {
            ForEach(history.saved) { s in
                Button(history.unreadable.contains(s.id) ? L("\(Self.day(s.date)), cannot be read") : Self.day(s.date)) { history.choose(s, other) }
                    .disabled(s.id == other.id || history.unreadable.contains(s.id))
            }
        }
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(Self.day(now.date))
        .help(label)
    }

    private func total(_ title: String, _ sum: (bytes: UInt64, isAtLeast: Bool), _ sign: String, _ tokens: ThemeTokens) -> some View {
        let size = sum.bytes == 0 ? "0" : sign + Amount.size(sum.bytes)
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).scaledFont(size: 12).foregroundStyle(tokens.mutedColor)
            Text(sum.isAtLeast ? L("at least \(size)") : size).scaledFont(size: 20, weight: .semibold).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: What has changed

    @ViewBuilder private func list(_ growth: Growth) -> some View {
        if growth.changes.isEmpty { Text(L("Nothing that can be compared has changed.")).scaledFont(size: 13) }
        else { GrowthCard(title: L("Changed · \(growth.changes.count)"), changes: growth.changes, model: model) }
        if !growth.unclear.isEmpty { GrowthCard(title: L("Cannot be compared · \(growth.unclear.count)"), changes: growth.unclear, model: model) }
    }

    private func empty(_ tokens: ThemeTokens) -> some View {
        ContentUnavailableView {
            Label(history.saved.isEmpty ? L("No scans yet") : L("Nothing to compare yet"), systemImage: "clock.arrow.circlepath")
        } description: {
            if let first = history.saved.first(where: { !history.unreadable.contains($0.id) }) {
                Text(L("The scan of \(Self.day(first.date)) is saved. After the next one Ahti shows here what has grown since."))
            } else { Text(L("Ahti saves every finished scan. From the second one on it shows here what has grown.")) }
        } actions: {
            Button(L("Read the Disk Again")) { Task { await model.scan() } }.buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette())).disabled(!model.isIdle)
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: The history

    private func scans(_ tokens: ThemeTokens) -> some View {
        let palette = tokens.pickerPalette()
        return DisclosureGroup(L("Saved scans: \(history.saved.count), \(Amount.size(history.bytes))"), isExpanded: $shows) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(history.saved) { s in
                        HStack(spacing: 8) {
                            Text(Self.day(s.date))
                            if history.unreadable.contains(s.id) { Label(L("Cannot be read"), systemImage: "exclamationmark.triangle").foregroundStyle(tokens.mutedColor) }
                            Spacer(minLength: 8)
                            Text(Amount.size(s.bytes)).foregroundStyle(tokens.mutedColor).monospacedDigit()
                            GlyphButton(.close, label: L("Delete the scan of \(Self.day(s.date))"), palette: palette) { asks = .one(s) }
                        }
                        .scaledFont(size: 12).padding(.horizontal, 12).padding(.vertical, 4)
                        if s.id != history.saved.last?.id { tokens.lineColor.frame(height: 1).padding(.horizontal, 12) }
                    }
                }
                .background(tokens.elevatedColor, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
                Text(L("The history stays on this Mac: names, folders, sizes and dates, never what is in a file. Ahti keeps up to \(history.most) scans and \(Amount.size(history.room)), then the oldest one goes."))
                    .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
                Button(L("Delete All…")) { asks = .all }.buttonStyle(QuietButtonStyle(palette: palette, role: .destructive))
            }
        }
        .disclosureGroupStyle(.fullRow)
        .scaledFont(size: 12)
    }
}

/// What makes the two scans different before any size is compared.
struct GrowthNotes: View {
    let growth: Growth
    @Environment(\.tokens) private var tokens

    var body: some View {
        let lines = [
            growth.opened > 0 ? L(growth.opened, "%@ folder could be read only in the later scan. What is in it may not be new.|%@ folders could be read only in the later scan. What is in them may not be new.") : nil,
            growth.closed > 0 ? L(growth.closed, "%@ folder could be read only in the earlier scan. What is in it may still be there.|%@ folders could be read only in the earlier scan. What is in them may still be there.") : nil,
            growth.stayedClosed > 0 ? L(growth.stayedClosed, "%@ folder could not be read in either scan, so nothing is known about it.|%@ folders could not be read in either scan, so nothing is known about them.") : nil,
            growth.scopeDiffers ? L("The two scans did not look in the same places. Only what both have seen is compared.") : nil].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) { ForEach(lines, id: \.self) { Label($0, systemImage: "info.circle").labelStyle(GitLabel()).fixedSize(horizontal: false, vertical: true) } }
                .scaledFont(size: 12)
        }
    }
}

struct GrowthCard: View {
    let title: String
    let changes: [Growth.Change]
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoLabel(title, size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor).padding(.horizontal, 4)
            LazyVStack(spacing: 0) {
                ForEach(changes) { c in
                    GrowthRow(change: c, name: model.name(of: c.path), folder: model.places.short(c.path))
                    if c.id != changes.last?.id { tokens.lineColor.frame(height: 1).padding(.horizontal, 12) }
                }
            }
            .background(tokens.elevatedColor, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
        }
    }
}

struct GrowthRow: View {
    let change: Growth.Change
    let name: String
    let folder: String
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: change.symbol).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).scaledFont(size: 13, weight: .semibold).lineLimit(1).truncationMode(.middle)
                Text(folder).scaledFont(size: 11).foregroundStyle(tokens.mutedColor).lineLimit(1).truncationMode(.middle).help(folder)
                ForEach(change.remarks, id: \.self) { Text($0).scaledFont(size: 11).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                if let difference = change.difference { Text(difference).scaledFont(size: 13, weight: .semibold) }
                Text("\(change.before.text) → \(change.after.text)").scaledFont(size: 11).foregroundStyle(tokens.mutedColor)
            }
            .monospacedDigit().fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

extension Growth.Size {
    var text: String {
        switch self {
        case .exact(let n): Amount.size(n)
        case .none: L("not there")
        case .below(let n): L("under \(Amount.size(n))")
        case .unread: L("not read")
        case .outside: L("not looked at")
        }
    }
}

extension Growth.Change {
    var symbol: String {
        switch kind {
        case .grew, .rose: "arrow.up.right"
        case .shrank, .fell: "arrow.down.right"
        case .appeared: "plus.circle"
        case .gone: "minus.circle"
        case .unclear: "questionmark.circle"
        }
    }

    /// "+1.2 GB", or the least it can be; nil when nobody can tell.
    var difference: String? {
        guard let delta else { return nil }
        let size = (delta < 0 ? "−" : "+") + Amount.size(delta.magnitude)
        return isAtLeast ? L("at least \(size)") : size
    }

    /// What the numbers alone do not say.
    var remarks: [String] {
        let first: String? = switch kind {
        case .appeared: L("New since the earlier scan")
        case .gone: L("No longer there")
        case .grew: crossed ? L("Was too small for the map before") : nil
        case .shrank: crossed ? L("Now too small for the map") : nil
        case .rose: L("Was small or not there: the earlier scan did not note which")
        case .fell: L("Now small or not there: the later scan did not note which")
        case .unclear(.access): L("Some or all of it could be read in only one of the scans")
        case .unclear(.scope): L("Only one of the scans looked everywhere here")
        case .unclear(.names): L("Its files have names in other folders too and may have been counted there")
        case .unclear(.detail): L("One of the scans did not note enough about it")
        }
        return [first, partly ? L("A part of it could not be read") : nil].compactMap { $0 }
    }
}
