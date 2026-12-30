import BobukCore
import AhtiCore
import BobukUI
import SwiftUI

/// Everything the rule caught, biggest first, and the one button that acts on it.
struct ThingsList: View {
    @Bindable var model: Model
    /// The keys of the list work as soon as a thing is chosen, on the map too.
    @FocusState private var focused: Bool
    @Environment(\.tokens) private var tokens

    var body: some View {
        let level = model.level, listed = level.listed
        VStack(spacing: 0) {
            helpers.padding(.horizontal, 16).padding(.vertical, 12).opacity(model.isReading ? 0 : 1)
            tokens.lineColor.frame(height: 1)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        MonoLabel(L("In the list · \(listed.count)"), size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor).padding(.horizontal, 4)
                        if !listed.isEmpty { card(listed, level) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .focusable()
                .focused($focused)
                .onAppear {
                    focused = true
                    if let id = model.selection { scroll.scrollTo(id) }
                }
                .focusEffectDisabled()
                .onKeyPress(.space) {
                    guard let it = model.selected else { return .ignored }
                    model.toggle(it)
                    return .handled
                }
                .onKeyPress(.return) {
                    guard let it = model.selected else { return .ignored }
                    open(it)
                    return .handled
                }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                    model.step(press.key == .downArrow ? 1 : -1)
                    return .handled
                }
                .onChange(of: model.selection) { _, id in
                    focused = true
                    if let id { scroll.scrollTo(id) }
                }
            }
            .opacity(model.isReading ? 0 : 1)

            tokens.lineColor.frame(height: 1)
            VStack(spacing: 8) {
                if let note = model.note {
                    HStack(alignment: .firstTextBaseline) {
                        Text(note).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).frame(maxWidth: .infinity, alignment: .leading)
                        if !model.swept.isEmpty { Button(L("Put Back")) { Task { await model.undo() } }.buttonStyle(QuietButtonStyle(palette: palette, height: 24)).disabled(!model.isIdle).help(L("Put back from the Trash, ⌘Z")) }
                    }
                }
                RemovalFooter(model: model)
            }
            .padding(16)
        }
        .animation(.spring(duration: 0.3, bounce: 0), value: model.work)
        .animation(.spring(duration: 0.3, bounce: 0), value: model.isChanging)
        .task(id: model.freesKey) { await model.countFrees() }
    }

    private var palette: PickerPalette { tokens.pickerPalette() }

    private func card(_ listed: [Item], _ level: Level) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(listed) { it in
                PickerRow(selected: it.id == model.selection, focused: focused && it.id == model.selection, palette: palette) {
                    ThingRow(item: it, marked: level.isMarked(it) && level.sealed == nil, locked: level.sealed != nil || !model.isIdle || it.fixed, advice: model.advice[it.id],
                             leftover: model.leftoverText(it), git: model.gitText(it), unsaved: !model.gitRisks(it).isEmpty,
                             toggle: { model.toggle(it) }, enter: { open(it) })
                }
                .overlay(alignment: .top) { if it.id != listed.first?.id, it.id != model.selection { tokens.lineColor.frame(height: 1).padding(.horizontal, 12) } }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { open(it) }
                .simultaneousGesture(TapGesture().onEnded { model.selection = it.id })
                .contextMenu { ThingMenu(model: model, item: it) }
                .accessibilityAddTraits(it.id == model.selection ? .isSelected : [])
                .id(it.id)
            }
        }
        .background(tokens.elevatedColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tokens.strokeColor, lineWidth: 1))
    }

    /// Who can help to tell what these things are.
    private var helpers: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(L("Sort Out with \(model.agentName())")) { model.askAgent(nil) }
                    .disabled(!model.scanned || model.level.items.isEmpty)
                    .help(L("Talk with an agent about these things, ⌘J. Names, folders, sizes and dates are sent, not the contents."))
                if !model.unknown.isEmpty {
                    Button("Jev: \(model.unknown.count)") { Task { await model.askJev() } }
                        .disabled(!model.isIdle)
                        .help(L("Ask Jev about unclear folders: \(model.unknown.count). Names are sent, not the contents."))
                }
            }
            HStack(spacing: 8) {
                Button(L("What Grew")) { model.showGrowth() }
                    .disabled(!model.scanned)
                    .help(L("What has changed on the disk between two scans, ⌘G"))
                Button(L("Duplicates")) { model.showDuplicates() }
                    .disabled(!model.isIdle)
                    .help(L("Find files with the same contents, ⌘D. Nothing is read before you start it."))
            }
            if !model.suggested.isEmpty {
                Button(L("Mark What Is Suggested: \(model.suggested.count)")) { model.markSuggested() }
                    .disabled(!model.isIdle)
                    .help(L("Marks what the agent suggests to remove. Mark personal things yourself."))
            }
        }
        .buttonStyle(QuietButtonStyle(palette: palette))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func open(_ it: Item) { if it.opens { Task { await model.enter(it) } } else if it.placed { model.reveal(it) } }
}

/// The numbers, the risk and the button that acts on them, or how far that action is.
struct RemovalFooter: View {
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        let summary = model.summary
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let work = model.work {
                    figures(Amount.size(work.bytes), nil, model.busy == .restore ? L("Already back") : L("Already in the Trash"))
                } else if model.level.sealed != nil {
                    Text(L("View only")).scaledFont(size: 12).foregroundStyle(tokens.mutedColor)
                } else if summary.isEmpty {
                    Text(summary.count).scaledFont(size: 13, weight: .semibold)
                } else {
                    figures(summary.frees.map { Amount.size($0) } ?? "…", summary.count, summary.explanation)
                    if let text = summary.warning { warning(text, summary.alarm.role) }
                }
            }
            .opacity(model.isReading ? 0 : 1)
            if model.isChanging { WorkView(model: model) }
            else if model.level.sealed == nil {
                let command = model.removal
                Button { Task { await model.sweep() } } label: { Text(title).frame(maxWidth: .infinity) }
                    .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), prominent: true, height: 34, role: command.role))
                    .disabled(!model.canSweep)
                    .help(command.help ?? command.action)
                    .accessibilityHint(summary.warning ?? "")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func figures(_ size: String, _ count: String?, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(size).scaledFont(size: 20, weight: .semibold).monospacedDigit().contentTransition(.numericText()).fixedSize()
                Spacer(minLength: 0)
                if let count { Text(count).scaledFont(size: 12).monospacedDigit().multilineTextAlignment(.trailing) }
            }
            Text(text).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func warning(_ text: String, _ role: CommandRole) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol = role.symbolName { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text).lineLimit(5).fixedSize(horizontal: false, vertical: true)
        }
        .scaledFont(size: 12, weight: role == .normal ? .regular : .medium)
        .foregroundStyle(tokens.pickerPalette().riskColor(for: role).map { Color(nsColor: $0) } ?? tokens.mutedColor)
        .help(text)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        model.busy == .ask ? L("Asking Jev…") : model.busy == .git ? L("Checking git…") : model.level.tool?.button ?? L("Move to Trash")
    }
}

extension RemovalSummary.Alarm {
    var role: CommandRole { switch self { case .none: .normal; case .warning: .warning; case .destructive: .destructive } }
}

extension Model {
    /// The command of the button and of the hint under the map. The Trash gives things back, a program does not.
    var removal: ShortcutHint {
        guard let tool = level.tool else { return ShortcutHint("⌘⌫", L("to Trash"), help: "\(L("Move to Trash")), ⌘⌫") }
        return ShortcutHint("⌘⌫", L("delete"), role: .destructive, help: L("\(tool.name) deletes it, past the Trash"))
    }
}

/// What is being moved right now and how much is left. The spinner turns even while one big thing takes long.
struct WorkView: View {
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let w = model.work, w.total > 1 { Text(L("\(min(w.done + 1, w.total)) of \(w.total)")).foregroundStyle(tokens.mutedColor).monospacedDigit().contentTransition(.numericText()) }
            }
            if let w = model.work, w.total > 1 { ProgressView(value: Double(w.done), total: Double(w.total)).progressViewStyle(ThickBar()) }
            if let w = model.work, w.total > 1 {
                Button(w.stopping ? L("Stopping…") : L("Stop")) { model.cancel() }
                    .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), height: 24))
                    .keyboardShortcut(.cancelAction).disabled(w.stopping).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .scaledFont(size: 12)
        .accessibilityElement(children: .contain)
        .transition(.opacity)
    }

    private var title: String {
        switch model.busy {
        case .restore: L("Putting back “\(model.work?.name ?? "")”")
        case .tool: L("\(model.level.tool?.name ?? "") is deleting")
        default: L("Moving “\(model.work?.name ?? "")”")
        }
    }
}

/// A wider bar than the system's thin line, moving with a spring from thing to thing.
struct ThickBar: ProgressViewStyle {
    @Environment(\.tokens) private var tokens
    func makeBody(configuration c: Configuration) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(tokens.lineColor)
                Capsule().fill(tokens.accentColor).frame(width: max(8, geo.size.width * (c.fractionCompleted ?? 0)))
            }
        }
        .frame(height: 8)
    }
}

struct ThingRow: View {
    let item: Item
    @Environment(\.tokens) private var tokens
    let marked: Bool
    let locked: Bool
    var advice: Advice?
    /// Its app has been removed: what that means.
    var leftover: String?
    var git: String?
    /// The removal would lose something that is nowhere else.
    var unsaved = false
    let toggle: () -> Void
    let enter: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Toggle(item.name, isOn: Binding(get: { marked }, set: { _ in toggle() })).labelsHidden().toggleStyle(.checkbox).disabled(locked)
            Icon(item: item)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).scaledFont(size: 13, weight: .semibold).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Circle().fill(item.care.color).frame(width: 6, height: 6)
                    Text(Words.line(item)).lineLimit(1)
                }
                .scaledFont(size: 11).foregroundStyle(tokens.mutedColor)
                if leftover != nil { Label(L("App removed"), systemImage: "app.dashed").labelStyle(GitLabel()).scaledFont(size: 11).foregroundStyle(tokens.inkColor) }
                if let git {
                    Label(git, systemImage: unsaved ? "exclamationmark.triangle.fill" : "arrow.triangle.branch").labelStyle(GitLabel())
                        .scaledFont(size: 11).foregroundStyle(unsaved ? tokens.inkColor : tokens.mutedColor).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                if let advice { Text(advice.text).scaledFont(size: 11).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Amount.size(item.bytes)).scaledFont(size: 13).foregroundStyle(marked ? tokens.inkColor : tokens.mutedColor)
                if item.shares { Text(L("frees \(item.frees < 1_000_000 ? "0" : Amount.size(item.frees))")).scaledFont(size: 11).foregroundStyle(tokens.mutedColor) }
            }
            .monospacedDigit().fixedSize()
            Button(L("Inside"), systemImage: "chevron.forward", action: enter)
                .labelStyle(.iconOnly).buttonStyle(.borderless).help(L("Look inside, ⌘↓"))
                .opacity(item.opens ? 1 : 0).disabled(!item.opens).accessibilityHidden(!item.opens)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .help("\(Words.since(item)). \(leftover ?? item.after)\(item.shares ? L(" Frees \(Words.frees(item.frees)): some of the files are clones and share space with others.") : "")\(git.map { " \($0)." } ?? "")\(advice.map { " " + $0.text } ?? "")")
    }
}

/// The sign close to the first line.
struct GitLabel: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) { c.icon.scaledFont(size: 9); c.title }
    }
}

/// The icon Finder shows, or a symbol for what is not one file or folder of its own.
struct Icon: View {
    let item: Item
    @Environment(\.panelTextScale) private var scale
    @Environment(\.tokens) private var tokens
    var body: some View {
        Group {
            if item.order == nil, item.parts.isEmpty, !item.fixed { Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable() }
            else { Image(systemName: item.symbol).foregroundStyle(tokens.mutedColor) }
        }
        .frame(width: 24 * scale, height: 24 * scale)
        .accessibilityHidden(true)
    }
}

struct ThingMenu: View {
    let model: Model
    let item: Item

    var body: some View {
        if item.opens { Button(L("Look Inside")) { Task { await model.enter(item) } }.disabled(!model.isIdle) }
        if item.placed { Button(L("Show in Finder")) { model.reveal(item) } }
        Button(L("Ask \(model.agentName())…")) { model.askAgent(item) }
        if model.reports[item.id]?.states.contains(where: \.canAsk) == true { Button(L("Check with the git Server")) { Task { await model.askServer(item) } }.disabled(!model.isIdle) }
        Divider()
        Button(model.level.isMarked(item) ? L("Unmark") : L("Mark")) { model.toggle(item) }.disabled(model.level.sealed != nil || !model.isIdle || item.fixed)
        if model.level.pinned.contains(item.id) { Button(L("Remove from List")) { model.unlist(item) }.disabled(!model.isIdle) }
    }
}
