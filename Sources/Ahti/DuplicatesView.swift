import AhtiCore
import AppKit
import BobukCore
import BobukUI
import Observation
import SwiftUI

/// What the search for equal files has found and what is chosen there. The marks of the map are another thing.
@MainActor @Observable final class Duplicates {
    /// It stands where the map is.
    var isShown = false
    /// The smallest file to look at, in megabytes, as the person writes it.
    var limit = "\(DuplicateSearch.usual / 1_000_000)"
    var choice = DuplicateChoice()
    /// How far the search is, or how far it came.
    var count = DuplicateProgress.Count()
    /// A search has come to its end, so an empty list means that there is nothing.
    private(set) var isKnown = false
    @ObservationIgnored private var halt: () -> Void = {}

    /// Nil when the text is no size.
    var least: UInt64? {
        let text = limit.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let mb = Double(text), mb >= 0, mb <= 1e9 else { return nil }
        return UInt64((mb * 1e6).rounded())
    }

    func stops(_ halt: @escaping () -> Void) { self.halt = halt }
    func stop() { halt() }
    func begin(_ halt: @escaping () -> Void) { (choice, count, isKnown) = (DuplicateChoice(), .init(), false); stops(halt) }
    func finish(_ got: DuplicateResult?, _ count: DuplicateProgress.Count) {
        self.count = count
        if let got { (choice, isKnown) = (DuplicateChoice(got.groups), true) }
        halt = {}
    }
}

struct DuplicatesView: View {
    @Bindable var model: Model
    @State private var showsSkips = false
    @Environment(\.tokens) private var tokens
    @Environment(\.panelTextScale) private var scale

    private var state: Duplicates { model.duplicates }
    private var palette: PickerPalette { tokens.pickerPalette() }

    /// For the previews: what was not compared is open.
    init(model: Model, showsSkips: Bool = false) { self.model = model; _showsSkips = State(initialValue: showsSkips) }

    var body: some View {
        VStack(spacing: 0) {
            head
            tokens.lineColor.frame(height: 1)
            Group {
                if model.busy == .duplicates { DuplicateSearching(count: state.count) { model.cancel() } }
                else if !state.choice.groups.isEmpty { groups }
                else { empty }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            tokens.lineColor.frame(height: 1)
            footer
        }
        // As for the hints of the window: without it these texts ask for the height they would need with no width at all.
        .frame(minWidth: 600)
    }

    // MARK: The start

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L("Files of at least")).scaledFont(size: 13).fixedSize()
                TextField(L("Size in MB"), text: Binding(get: { state.limit }, set: { state.limit = $0 }), prompt: Text(verbatim: "10"))
                    .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.trailing).scaledFont(size: 13).frame(width: 72 * max(1, scale)).onSubmit(find)
                Text(L("MB")).scaledFont(size: 13).fixedSize()
                Button(state.isKnown ? L("Search Again") : L("Find Duplicates"), action: find)
                    .buttonStyle(QuietButtonStyle(palette: palette, prominent: !state.isKnown)).disabled(state.least == nil).fixedSize()
                Spacer(minLength: 8)
                if !state.choice.groups.isEmpty { KeepMenu(title: L("In All Groups"), model: model, group: nil).fixedSize() }
            }
            .disabled(!model.isIdle)
            Text(state.least == nil ? L("Write a size in megabytes. 0 looks at every file, empty ones too.")
                : L("Ahti reads whole files here to compare them, only on this Mac. Reading the disk for the map never opens them: it goes by names, sizes and dates."))
                .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func find() { Task { await model.findDuplicates() } }

    @ViewBuilder private var empty: some View {
        if state.isKnown {
            ScrollView {
                VStack(spacing: 24) {
                    ContentUnavailableView(L("No equal files"), systemImage: "doc.on.doc", description: Text(L("No two files of this size have the same contents in the places that were searched.")))
                    skips
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView(L("Files with the same contents"), systemImage: "doc.on.doc",
                                   description: Text(L("Ahti looks in your own folders. Programs and their data, builds, caches, packages, hidden places and files kept by git stay out.")))
        }
    }

    // MARK: The groups

    private var groups: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(state.choice.groups) { DuplicateCard(group: $0, model: model) }
                skips
            }
            .padding(16)
        }
    }

    @ViewBuilder private var skips: some View {
        let all = state.count.skipped.sorted { $0.key < $1.key }
        VStack(alignment: .leading, spacing: 8) {
            Text("\(L(state.count.files, "%@ file looked at|%@ files looked at")). \(L("Read from files: \(Amount.size(state.count.read))")).").scaledFont(size: 12).foregroundStyle(tokens.mutedColor)
            if !all.isEmpty {
                DisclosureGroup(L("Not compared: \(all.reduce(0) { $0 + $1.value }.said)"), isExpanded: $showsSkips) {
                    VStack(alignment: .leading, spacing: 4) { ForEach(all, id: \.key) { Text($0.key.text($0.value)).fixedSize(horizontal: false, vertical: true) } }
                        .foregroundStyle(tokens.mutedColor).frame(maxWidth: .infinity, alignment: .leading)
                }
                .disclosureGroupStyle(.fullRow)
                .scaledFont(size: 12)
            }
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The end

    private var footer: some View {
        let selected = state.choice.selected
        return VStack(alignment: .leading, spacing: 8) {
            if let note = model.note {
                HStack(alignment: .firstTextBaseline) {
                    Text(note).scaledFont(size: 12).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if !model.swept.isEmpty { Button(L("Put Back")) { Task { await model.undo() } }.buttonStyle(QuietButtonStyle(palette: palette, height: 24)).disabled(!model.isIdle).help(L("Put back from the Trash, ⌘Z")) }
                }
            }
            if model.isChanging { WorkView(model: model) }
            else {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        if selected.isEmpty { Text(L("Nothing marked")).scaledFont(size: 13, weight: .semibold) }
                        else {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Amount.size(selected.reduce(0) { $0 + $1.bytes })).scaledFont(size: 20, weight: .semibold)
                                Text(L("Marked \(selected.count.said) of \(state.choice.groups.reduce(0) { $0 + $1.files.count }.said)")).scaledFont(size: 12)
                                Text(L("Frees: \(DuplicateFile.reclaim(selected).text)")).scaledFont(size: 12, weight: .semibold)
                            }
                            .monospacedDigit()
                        }
                        Text(L("An estimate of the blocks that come free once the Trash is empty. The free space of the disk may grow by less or later: clones, other names of a file and snapshots can hold the same blocks."))
                            .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(L("Move to Trash")) { Task { await model.sweepDuplicates() } }
                        .buttonStyle(QuietButtonStyle(palette: palette, prominent: true, height: 34)).disabled(!model.canSweepDuplicates).fixedSize()
                        .help(L("Every file is compared again with one that stays, then it moves. ⌘⌫"))
                }
            }
        }
        .padding(16)
    }
}

private extension Int {
    /// As the chosen language writes it.
    var said: String { formatted(.number.locale(L10n.speech.locale)) }
}

/// How far the search is, in words and numbers.
struct DuplicateSearching: View {
    let count: DuplicateProgress.Count
    let stop: () -> Void
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(stage).scaledFont(size: 13, weight: .semibold)
            if count.total > 0 {
                ProgressView(value: Double(min(count.checked, count.total)), total: Double(count.total)).progressViewStyle(ThickBar()).frame(width: 260)
                Text(L("Checked \(count.checked.said) of \(count.total.said)"))
            }
            Text(L(count.files, "%@ file looked at|%@ files looked at"))
            Text(L("Read from files: \(Amount.size(count.read))"))
            Text(L("Not compared: \(count.skipped.values.reduce(0, +).said)"))
            Button(L("Stop"), action: stop).buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette())).keyboardShortcut(.cancelAction)
        }
        .scaledFont(size: 12)
        .foregroundStyle(tokens.mutedColor)
        .monospacedDigit()
    }

    private var stage: String {
        switch count.stage {
        case .listing: L("Looking at names, sizes and dates")
        case .git: L("Asking git which files it keeps")
        case .sampling: L("Reading short samples")
        case .comparing: L("Comparing whole contents")
        case .measuring: L("Working out what comes free")
        }
    }
}

/// The quick choices, for one group or for all.
struct KeepMenu: View {
    let title: String
    let model: Model
    let group: DuplicateGroup.ID?

    var body: some View {
        Menu(title) {
            Button(L("Keep the Oldest")) { model.keep(.oldest, in: group) }
            Button(L("Keep the Newest")) { model.keep(.newest, in: group) }
            Button(L("Keep Files in a Folder…")) { if let folder { model.keep(.folder(folder), in: group) } }
            Divider()
            Button(L("Unmark All")) { model.unmarkDuplicates(in: group) }
        }
        .disabled(!model.isIdle)
    }

    private var folder: String? {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.prompt) = (false, true, L("Keep"))
        panel.message = L("Files in this folder and below it stay, the others of their groups are marked.")
        panel.directoryURL = URL(fileURLWithPath: model.places.home)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

struct DuplicateCard: View {
    let group: DuplicateGroup
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        let choice = model.duplicates.choice
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(L(group.files.count, "%@ equal file|%@ equal files")).scaledFont(size: 13, weight: .semibold)
                Text(L("\(Amount.size(group.files[0].bytes)) each")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor)
                Spacer(minLength: 8)
                Text(L("Can free: \(group.potential.text)")).scaledFont(size: 12).help(L("The most that comes free while one file stays."))
                KeepMenu(title: L("Choose"), model: model, group: group.id).fixedSize()
            }
            .monospacedDigit()
            .padding(.horizontal, 4)
            LazyVStack(spacing: 0) {
                ForEach(group.files) { f in
                    DuplicateRow(file: f, folder: model.places.rel(f.folder).map { "~/" + $0 } ?? "~", marked: choice.marked.contains(f.id), doubt: choice.doubts[f.id] != nil,
                                 why: choice.doubts[f.id] ?? choice.refusals[f.id], locked: !model.isIdle || !choice.mayToggle(f.id)) { model.toggle(f) }
                        .contextMenu { Button(L("Show in Finder")) { model.reveal(f.item) } }
                    if f.id != group.files.last?.id { tokens.lineColor.frame(height: 1).padding(.horizontal, 12) }
                }
            }
            .background(tokens.elevatedColor)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
        }
    }
}

struct DuplicateRow: View {
    let file: DuplicateFile
    let folder: String
    let marked: Bool
    /// It is no longer known to be equal to the others.
    let doubt: Bool
    /// Why the last removal left it here.
    let why: String?
    let locked: Bool
    let toggle: () -> Void
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 8) {
            Toggle(L("“\(file.name)” to the Trash"), isOn: Binding(get: { marked }, set: { _ in toggle() })).labelsHidden().toggleStyle(.checkbox).disabled(locked)
                .help(locked && !doubt ? L("At least one file of a group stays.") : "")
            Icon(item: file.item)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).scaledFont(size: 13, weight: .semibold).lineLimit(1).truncationMode(.middle)
                Text(folder).scaledFont(size: 11).foregroundStyle(tokens.mutedColor).lineLimit(1).truncationMode(.middle).help(file.paths.joined(separator: "\n"))
                Text(dates).scaledFont(size: 11).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
                if let why { Label(why, systemImage: "exclamationmark.triangle.fill").labelStyle(GitLabel()).scaledFont(size: 11).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Amount.size(file.bytes)).scaledFont(size: 13)
                Text(L("Frees: \(file.reclaim.text)")).scaledFont(size: 11).foregroundStyle(tokens.mutedColor)
                    .help(file.ties == nil ? L("The disk does not say what this file shares with others.") : L("If only this one goes. Files that share blocks free them together."))
            }
            .monospacedDigit().fixedSize()
            fate.frame(minWidth: 116, alignment: .leading).fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(marked ? tokens.accentColor.opacity(0.14) : .clear)
        .accessibilityElement(children: .contain)
    }

    /// In words and with a sign, so that the colour is never the only difference.
    private var fate: some View {
        Label(doubt ? L("Not checked") : marked ? L("To the Trash") : L("Stays"), systemImage: doubt ? "questionmark.circle" : marked ? "trash.fill" : "checkmark.circle")
            .scaledFont(size: 12, weight: marked ? .semibold : .regular)
            .foregroundStyle(marked ? tokens.inkColor : tokens.mutedColor)
    }

    private var dates: String {
        [L("Changed \(WhatGrewView.day(file.modified))"), file.paths.count > 1 ? L(file.paths.count, "%@ name of one file|%@ names of one file, they go together") : nil,
         file.hasOtherNames ? L("has a name outside the search too") : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
