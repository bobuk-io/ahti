import AhtiCore
import AppKit
import BobukCore
import BobukUI
import Observation
import SwiftUI

/// The apps of this Mac and what the person has chosen about one of them. It knows nothing of the map, of its sizes and ages.
@MainActor @Observable final class ApplicationsState {
    /// What waits for the person's yes. Each way out has a question of its own.
    enum Question: Equatable {
        case trash(InstalledApp, [AppFiles.File])
        case homebrew(InstalledApp, HomebrewInstall)
    }
    /// What has really happened to an app and its files.
    struct Report: Equatable {
        struct Stayed: Equatable { var path: String, why: String }
        var name: String, moved: [String], stayed: [Stayed]
    }

    var query = ""
    var order = AppOrder.name
    private(set) var list: [InstalledApp] = []
    /// Folders with apps that could not be read.
    private(set) var closed: [String] = []
    private(set) var isRead = false
    private(set) var selection: InstalledApp.ID?
    /// What was found beside the chosen app; nil while it is being looked for.
    var files: AppFiles?
    /// Which of it goes too. Empty for every app until the person says so.
    var chosen: Set<AppFiles.Kind> = []
    var question: Question?
    /// Why the chosen app could not go.
    var doubt: AppDoubt?
    var report: Report?

    var selected: InstalledApp? { list.first { $0.id == selection } }
    var shown: [InstalledApp] { InstalledApp.search(order.sorted(list), query) }
    /// Homebrew removes only its app, so with it there is nothing to choose.
    func offers(_ kind: AppFiles.Kind) -> Bool { selected?.method == .trash && files?.of(kind).isEmpty == false }
    var chosenFiles: [AppFiles.File] { AppFiles.Kind.allCases.filter { chosen.contains($0) && offers($0) }.flatMap { files?.of($0) ?? [] } }

    func select(_ id: InstalledApp.ID?) { (selection, files, chosen, doubt, report) = (id, nil, [], nil, nil) }
    func change(_ id: InstalledApp.ID, _ how: (inout InstalledApp) -> Void) { if let i = list.firstIndex(where: { $0.id == id }) { how(&list[i]) } }

    func take(_ new: Applications.Listing, fresh: Bool) {
        let old = Dictionary(list.map { ($0.id, $0) }) { a, _ in a }
        (list, closed, isRead) = (new.apps, new.closed, true)
        for i in list.indices {
            guard let known = old[list[i].id], known.ino == list[i].ino, known.dev == list[i].dev else { continue }
            if !fresh { (list[i].size, list[i].method) = (known.size, known.method) }
        }
        guard let id = selection else { return }
        if selected == nil {
            // The reason outlives the app, or nobody would read why it has gone from the list.
            let why = doubt
            select(nil)
            doubt = why
        } else if fresh || old[id]?.ino != selected?.ino { files = nil; chosen = [] }
    }
}

// MARK: Words

extension AppOrder {
    var title: String { switch self { case .name: L("By Name"); case .size: L("By Size"); case .folder: L("By Folder") } }
}

extension AppFiles.Kind {
    var title: String { switch self { case .settings: L("Settings"); case .caches: L("Caches and logs"); case .data: L("Data") } }
    /// What the person loses with it.
    var loss: String {
        switch self {
        case .settings: L("If you install the app again, it starts as new: its choices and window positions are gone.")
        case .caches: L("The app makes them again when it needs them. Old logs are gone.")
        case .data: L("This can hold documents, projects, history and sign-ins that are nowhere else. Apps from the App Store keep their settings here too.")
        }
    }
}

extension InstalledApp.Size {
    var text: String { switch self { case .asking: "…"; case .known(let n): Amount.size(n); case .unknown: L("Size unknown") } }
}

extension InstalledApp {
    var state: String { switch runs { case true?: L("Running"); case false?: L("Not running"); case nil: L("Unknown whether it runs") } }
    /// Short, for the list.
    var way: String {
        switch method {
        case nil: L("Checking…")
        case .trash?: L("To the Trash")
        case .homebrew?: L("By Homebrew")
        case .unknown?: L("Way unknown")
        case .refused?: L("Not removed here")
        }
    }
}

extension AppDoubt {
    func text(_ name: String) -> String {
        switch self {
        case .runs: L("“\(name)” is running. Close it yourself, then try again. Nothing was changed.")
        case .why(let why): "\(L("Nothing was changed.")) \(why.sentence)"
        }
    }
}

private extension String {
    var sentence: String { hasSuffix(".") || hasSuffix("…") ? self : self + "." }
}

private extension Places {
    /// "~/Library/…" for the home folder.
    func short(_ path: String) -> String { rel(path).map { "~/" + $0 } ?? path }
}

// MARK: The window

struct ApplicationsView: View {
    let model: Model
    @Environment(\.tokens) private var tokens
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        HStack(spacing: 0) {
            ApplicationList(model: model).frame(width: 340 * min(1.2, max(1, scale)))
            tokens.lineColor.frame(width: 1)
            Group {
                if let question = model.applications.question { ApplicationQuestion(model: model, question: question) }
                else { ApplicationDetail(model: model) }
            }
            // As for the hints of the window: without it these texts ask for the height they would need with no width at all.
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ApplicationList: View {
    let model: Model
    @FocusState private var focused: Bool
    @Environment(\.tokens) private var tokens
    private var state: ApplicationsState { model.applications }

    var body: some View {
        let shown = state.shown, palette = tokens.pickerPalette()
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                PickerSearchField(text: Binding(get: { state.query }, set: { state.query = $0 }), placeholder: L("Search by name"), accessibilityLabel: L("Search by name"), palette: palette)
                HStack {
                    MonoLabel(L("Apps · \(shown.count)"), size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor)
                    Spacer(minLength: 8)
                    Menu(state.order.title) { ForEach(AppOrder.allCases, id: \.self) { order in Button(order.title) { state.order = order } } }.fixedSize().accessibilityLabel(L("Order of the list"))
                }
            }
            .padding(16)
            tokens.lineColor.frame(height: 1)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shown) { app in
                            PickerRow(selected: app.id == state.selection, focused: focused && app.id == state.selection, palette: palette) { ApplicationRow(app: app, folder: model.places.short((app.path as NSString).deletingLastPathComponent)) }
                                .onTapGesture { focused = true; model.choose(application: app.id) }
                                .contextMenu { Button(L("Show in Finder")) { model.reveal(app.item) } }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(app.id == state.selection ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { model.choose(application: app.id) }
                                .id(app.id)
                        }
                    }
                    .padding(8)
                }
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                    step(press.key == .downArrow ? 1 : -1, shown.map(\.id))
                    return .handled
                }
                .onChange(of: state.selection) { _, id in if let id { scroll.scrollTo(id) } }
            }
            .overlay {
                if !state.isRead { ProgressView() }
                else if shown.isEmpty { ContentUnavailableView(state.list.isEmpty ? L("No apps to remove") : L("No app has such a name"), systemImage: "app.dashed") }
            }
            .frame(maxHeight: .infinity)
            tokens.lineColor.frame(height: 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Looks in /Applications and ~/Applications and one folder deeper. Apple's apps and Ahti are not listed."))
                if !state.closed.isEmpty { Text(L("Could not be read: \(state.closed.map(model.places.short).joined(separator: ", "))")) }
            }
            .scaledFont(size: 11).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        // The question stands beside the list, and it is about the app that was chosen before.
        .disabled(!model.isIdle || state.question != nil)
    }

    private func step(_ by: Int, _ ids: [InstalledApp.ID]) {
        guard !ids.isEmpty else { return }
        let now = state.selection.flatMap(ids.firstIndex)
        model.choose(application: ids[now.map { min(ids.count - 1, max(0, $0 + by)) } ?? (by > 0 ? 0 : ids.count - 1)])
    }
}

struct ApplicationRow: View {
    let app: InstalledApp
    let folder: String
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 8) {
            Icon(item: app.item)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(app.name).scaledFont(size: 13, weight: .semibold).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(app.size.text).scaledFont(size: 12).monospacedDigit().foregroundStyle(tokens.mutedColor).fixedSize()
                }
                Text(folder).scaledFont(size: 11).foregroundStyle(tokens.mutedColor).lineLimit(1).truncationMode(.middle)
                Text("\(app.state) · \(app.way)").scaledFont(size: 11).foregroundStyle(app.runs == false && app.method?.isKnown != false ? tokens.mutedColor : tokens.inkColor).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .help(app.path)
    }
}

/// A word and what is known about it.
private struct Fact: View {
    let title: String, text: String
    var role = CommandRole.normal
    @Environment(\.tokens) private var tokens

    var body: some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(tokens.mutedColor).gridColumnAlignment(.leading).fixedSize()
            Text(text).foregroundStyle(tokens.pickerPalette().riskColor(for: role).map { Color(nsColor: $0) } ?? tokens.inkColor)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scaledFont(size: 12)
    }
}

/// A sentence with a sign, so that the colour is never the only difference.
private struct Alarm: View {
    let text: String, role: CommandRole
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol = role.symbolName { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .scaledFont(size: 12, weight: .medium)
        .foregroundStyle(tokens.pickerPalette().riskColor(for: role).map { Color(nsColor: $0) } ?? tokens.inkColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(tokens.elevatedColor)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
    }
}

/// A path and what it takes, or why it stays.
private struct PathLine: View {
    let path: String, note: String
    /// The note stands under the path.
    var isLong = false
    @Environment(\.tokens) private var tokens

    var body: some View {
        let line = isLong ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        line {
            Text(path).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text(note).monospacedDigit().foregroundStyle(tokens.mutedColor).fixedSize(horizontal: !isLong, vertical: true)
        }
        .scaledFont(size: 12)
    }
}

/// What an app is, what was found beside it, and the button that asks.
struct ApplicationDetail: View {
    let model: Model
    @Environment(\.tokens) private var tokens
    private var state: ApplicationsState { model.applications }

    var body: some View {
        VStack(spacing: 0) {
            if state.selected == nil, state.report == nil { hint } else { ScrollView { ApplicationFacts(model: model).padding(16) } }
            if state.selected != nil || model.note != nil || state.doubt != nil || model.isChanging {
                tokens.lineColor.frame(height: 1)
                footer
            }
        }
    }

    private var hint: some View {
        VStack(spacing: 8) {
            Image(systemName: "app.badge.checkmark").scaledFont(size: 32).foregroundStyle(tokens.mutedColor).accessibilityHidden(true)
            Text(L("Choose an app")).scaledFont(size: 17, weight: .semibold)
            Text(L("Ahti shows what it is, what it has in your Library and how it can go. Nothing moves before you say yes."))
                .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        let palette = tokens.pickerPalette()
        return VStack(alignment: .leading, spacing: 8) {
            if let note = model.note {
                HStack(alignment: .firstTextBaseline) {
                    Text(note).scaledFont(size: 12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    if !model.swept.isEmpty, state.report != nil || state.selected == nil { Button(L("Put Back")) { Task { await model.undo() } }.buttonStyle(QuietButtonStyle(palette: palette, height: 24)).disabled(!model.isIdle).help(L("Put back from the Trash, ⌘Z")).fixedSize() }
                }
            }
            if let doubt = state.doubt { Alarm(text: doubt.text(state.selected?.name ?? ""), role: .warning) }
            if model.isChanging { WorkView(model: model) }
            else if let app = state.selected {
                let isBrew = if case .homebrew = app.method { true } else { false }
                HStack(spacing: 12) {
                    Text(L("You are asked once more before anything happens.")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(state.doubt == .runs ? L("Try Again") : isBrew ? Tool.brew.button : L("Move to Trash…")) { Task { await model.askToRemoveApplication() } }
                        .buttonStyle(QuietButtonStyle(palette: palette, prominent: true, height: 34, role: isBrew ? .destructive : .normal))
                        .disabled(!model.canRemoveApplication).fixedSize().help("⌘⌫")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }
}

/// What is known about the chosen app and what was found beside it, or what has happened to the last one.
struct ApplicationFacts: View {
    let model: Model
    @State private var showsKept: Bool
    @Environment(\.tokens) private var tokens
    private var state: ApplicationsState { model.applications }

    /// `showsKept` is for the previews: what is not offered is open.
    init(model: Model, showsKept: Bool = false) { self.model = model; _showsKept = State(initialValue: showsKept) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let app = state.selected { head(app); found(app) }
            else if let report = state.report { told(report) }
        }
    }

    private func head(_ app: InstalledApp) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Icon(item: app.item)
                Text(app.name).scaledFont(size: 20, weight: .semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Grid(horizontalSpacing: 16, verticalSpacing: 6) {
                Fact(title: L("Path"), text: model.places.short(app.path))
                Fact(title: L("Version"), text: app.version ?? L("Unknown"))
                Fact(title: L("Size"), text: app.size == .asking ? L("Measuring…") : app.size.text)
                Fact(title: L("State"), text: app.state, role: app.runs == false ? .normal : .warning)
                Fact(title: L("How it goes"), text: way(app), role: app.method?.isKnown == false ? .warning : .normal)
            }
        }
    }

    private func way(_ app: InstalledApp) -> String {
        switch app.method {
        case nil: L("Checking whether Homebrew installed it…")
        case .trash?: L("To the Trash. It can be put back until you empty the Trash.")
        case .homebrew(let install)?: L("Homebrew installed it as “\(install.cask.name)” and uninstalls it. That cannot be undone.")
        case .unknown(let why)?: "\(L("Unknown, so Ahti does not remove it.")) \(why.sentence)"
        case .refused(let why)?: "\(L("Not here.")) \(why.sentence)"
        }
    }

    @ViewBuilder private func found(_ app: InstalledApp) -> some View {
        if let files = state.files {
            VStack(alignment: .leading, spacing: 8) {
                MonoLabel(L("Found in your Library · \(files.found.count)"), size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor)
                if files.found.isEmpty { Text(L("Nothing that surely belongs to this app alone.")).scaledFont(size: 12) }
                else if case .homebrew = app.method { Text(L("Homebrew removes the app. Ahti does not touch these, and they stay unless the cask itself removes them.")).scaledFont(size: 12).fixedSize(horizontal: false, vertical: true) }
                else if app.method == .trash { Text(L("They stay unless you choose them.")).scaledFont(size: 12) }
                ForEach(AppFiles.Kind.allCases.filter { !files.of($0).isEmpty }, id: \.self) { kind in
                    Card {
                        if state.offers(kind) {
                            Toggle(isOn: Binding(get: { state.chosen.contains(kind) }, set: { _ in model.toggle(kind) })) { Text(kind.title).scaledFont(size: 13, weight: .semibold) }
                                .toggleStyle(.checkbox).disabled(!model.isIdle)
                            Text(kind.loss).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
                        } else { Text(kind.title).scaledFont(size: 13, weight: .semibold) }
                        ForEach(files.of(kind)) { PathLine(path: model.places.short($0.item.path), note: $0.size.text) }
                    }
                }
                Text(L("Ahti looks only in six places of your Library and takes only what bears exactly the identifier of this app. Other traces may remain."))
                    .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
                if !files.kept.isEmpty {
                    DisclosureGroup(L("Not offered: \(files.kept.count)"), isExpanded: $showsKept) {
                        VStack(alignment: .leading, spacing: 8) { ForEach(Array(files.kept.enumerated()), id: \.offset) { PathLine(path: model.places.short($1.path), note: $1.why, isLong: true) } }.padding(.top, 4)
                    }
                    .disclosureGroupStyle(.fullRow)
                    .scaledFont(size: 12)
                }
            }
        } else {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("Looking for its files…")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor) }
        }
    }

    private func told(_ report: ApplicationsState.Report) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("“\(report.name)” is in the Trash")).scaledFont(size: 20, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            Card {
                Text(L("Moved to the Trash: \(report.moved.count)")).scaledFont(size: 13, weight: .semibold)
                ForEach(report.moved, id: \.self) { PathLine(path: model.places.short($0), note: "") }
            }
            if !report.stayed.isEmpty {
                Card {
                    Alarm(text: L("Stayed where they were: \(report.stayed.count)"), role: .warning)
                    ForEach(report.stayed, id: \.path) { PathLine(path: model.places.short($0.path), note: $0.why, isLong: true) }
                }
            }
        }
    }
}

/// The last look before anything happens. Return and Esc both mean no.
struct ApplicationQuestion: View {
    let model: Model
    let question: ApplicationsState.Question
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(spacing: 0) {
            ScrollView { ApplicationTerms(model: model, question: question).padding(16) }
            tokens.lineColor.frame(height: 1)
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Button(L("Cancel")) { model.keepApplication() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(QuietButtonStyle(palette: palette, prominent: true, height: 34))
                    .help(L("Nothing changes. Return or Esc"))
                Button(isBrew ? L("Uninstall for Good") : L("Move to Trash")) { Task { await model.removeApplication(question) } }
                    .buttonStyle(QuietButtonStyle(palette: palette, height: 34, role: isBrew ? .destructive : .normal))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .background {
                Button("") { model.keepApplication() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
            }
        }
    }

    private var palette: PickerPalette { tokens.pickerPalette() }
    private var isBrew: Bool { if case .homebrew = question { true } else { false } }
}

/// What exactly is asked: every path, its size, and what it costs.
struct ApplicationTerms: View {
    let model: Model
    let question: ApplicationsState.Question
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch question {
            case .trash(let app, let files): trash(app, files)
            case .homebrew(let app, let install): homebrew(app, install)
            }
        }
    }

    /// The list goes on measuring while the question stands.
    private func size(_ app: InstalledApp) -> String {
        let now = model.applications.list.first { $0.id == app.id }?.size ?? app.size
        return now == .asking ? L("Size unknown") : now.text
    }

    private func title(_ text: String) -> some View { Text(text).scaledFont(size: 20, weight: .semibold).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private func trash(_ app: InstalledApp, _ files: [AppFiles.File]) -> some View {
        let kinds = AppFiles.Kind.allCases.filter { kind in files.contains { $0.kind == kind } }
        let left = AppFiles.Kind.allCases.filter { !kinds.contains($0) && model.applications.files?.of($0).isEmpty == false }
        title(L("Move “\(app.name)” to the Trash?"))
        Text(L("Everything below goes to the Trash and can be put back, with ⌘Z or the button, until you empty the Trash. After that it is gone for good.")).scaledFont(size: 12).fixedSize(horizontal: false, vertical: true)
        Card {
            Text(L("App")).scaledFont(size: 13, weight: .semibold)
            PathLine(path: model.places.short(app.path), note: size(app))
        }
        ForEach(kinds, id: \.self) { kind in
            Card {
                Text(kind.title).scaledFont(size: 13, weight: .semibold)
                if kind == .data { Alarm(text: kind.loss, role: .warning) } else { Text(kind.loss).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true) }
                ForEach(files.filter { $0.kind == kind }) { PathLine(path: model.places.short($0.item.path), note: $0.size == .asking ? L("Size unknown") : $0.size.text) }
            }
        }
        if !left.isEmpty { Text(L("Stays, because you did not choose it: \(left.map(\.title).joined(separator: ", ")).")).scaledFont(size: 12).fixedSize(horizontal: false, vertical: true) }
        Text(L("Right before the move Ahti looks at each of them again. What has changed stays.")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func homebrew(_ app: InstalledApp, _ install: HomebrewInstall) -> some View {
        title(L("Uninstall “\(app.name)” with Homebrew?"))
        Alarm(text: Tool.brew.warning, role: .destructive)
        Card {
            Text(L("Is deleted")).scaledFont(size: 13, weight: .semibold)
            PathLine(path: model.places.short(app.path), note: size(app))
        }
        Card {
            Text(L("The command that runs")).scaledFont(size: 13, weight: .semibold)
            Text(verbatim: Tool.brew.command(install)).scaledFont(size: 12, design: .monospaced).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        Text(L("The cask can also name helpers and other files of its own to remove. Ahti itself moves and deletes nothing, also when Homebrew fails: settings, caches and data are not chosen here."))
            .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
    }
}
