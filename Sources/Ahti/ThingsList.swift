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
        let level = model.level, listed = level.listed, marked = level.marked
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Words.size(model.work?.bytes ?? model.markedFrees)).font(.system(size: 20, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Text(model.work != nil ? (model.busy == .restore ? "Уже на месте" : "Уже в Корзине") : level.sealed != nil ? "Только просмотр" : marked.isEmpty ? "Ничего не отмечено, в списке \(listed.count)" : "\(marked.allSatisfy(\.tied) ? "Освободится" : "Освободится, самое большее"). Отмечено \(marked.count) из \(listed.count)\(looks)")
                    .font(.system(size: 12)).foregroundStyle(tokens.mutedColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            .opacity(model.isReading ? 0 : 1)
            .task(id: model.freesKey) { await model.countFrees() }

            helpers.padding(.horizontal, 16).padding(.bottom, 12).opacity(model.isReading ? 0 : 1)
            tokens.lineColor.frame(height: 1)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        MonoLabel("В списке · \(listed.count)", size: 10, tracking: 1.4).foregroundStyle(tokens.mutedColor).padding(.horizontal, 4)
                        if !listed.isEmpty { card(listed, level) }
                    }
                    .padding(16)
                }
                .focusable()
                .focused($focused)
                .onAppear { focused = true }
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
                        Text(note).font(.system(size: 12)).foregroundStyle(tokens.mutedColor).frame(maxWidth: .infinity, alignment: .leading)
                        if !model.swept.isEmpty { Button("Вернуть") { Task { await model.undo() } }.buttonStyle(QuietButtonStyle(palette: palette, height: 24)).disabled(!model.isIdle).help("Вернуть из Корзины, ⌘Z") }
                    }
                }
                if model.isChanging { WorkView(model: model) }
                else if level.sealed == nil {
                    Button { Task { await model.sweep() } } label: {
                        Text(title).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(QuietButtonStyle(palette: palette, prominent: true, height: 34))
                    .disabled(!model.canSweep)
                    .help(level.tool.map { "Удалит \($0.name), минуя Корзину" } ?? "⌘⌫")
                }
            }
            .padding(16)
        }
        .animation(.spring(duration: 0.3, bounce: 0), value: model.work)
        .animation(.spring(duration: 0.3, bounce: 0), value: model.isChanging)
    }

    private var palette: PickerPalette { tokens.pickerPalette() }

    private func card(_ listed: [Item], _ level: Level) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(listed) { it in
                ThingRow(item: it, marked: level.isMarked(it) && level.sealed == nil, locked: level.sealed != nil || !model.isIdle || it.fixed, advice: model.advice[it.id],
                         git: model.gitText(it), unsaved: !model.gitRisks(it).isEmpty,
                         toggle: { model.toggle(it) }, enter: { open(it) })
                    .background(it.id == model.selection ? tokens.selectionColor : .clear)
                    .overlay(alignment: .top) { if it.id != listed.first?.id { tokens.lineColor.frame(height: 1).padding(.horizontal, 12) } }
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
                Button("Разобрать с \(model.agentName())") { model.askAgent(nil) }
                    .disabled(!model.scanned || model.level.items.isEmpty)
                    .help("Чат с агентом об этих вещах, ⌘J. Уйдут имена, папки, размеры и даты, не содержимое.")
                if !model.unknown.isEmpty {
                    Button("Jev: \(model.unknown.count)") { Task { await model.askJev() } }
                        .disabled(!model.isIdle)
                        .help("Спросить Jev о непонятных папках: \(model.unknown.count). Уйдут имена, не содержимое.")
                }
            }
            if !model.suggested.isEmpty {
                Button("Отметить предложенное: \(model.suggested.count)") { model.markSuggested() }
                    .disabled(!model.isIdle)
                    .help("Отметит то, что агент предлагает убрать. Личное отмечайте сами.")
            }
        }
        .buttonStyle(QuietButtonStyle(palette: palette))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How big the marked things look when clones hide the truth.
    private var looks: String {
        let bytes = model.level.marked.reduce(0) { $0 + $1.bytes }
        return Double(model.markedFrees) < Double(bytes) * 0.9 ? ", на вид \(Words.size(bytes))" : ""
    }

    private var title: String {
        model.busy == .ask ? "Спрашиваю Jev…" : model.busy == .git ? "Проверяю git…" : model.level.tool?.button ?? "Убрать в Корзину"
    }

    private func open(_ it: Item) { if it.opens { Task { await model.enter(it) } } else if it.placed { model.reveal(it) } }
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
                if let w = model.work, w.total > 1 { Text("\(min(w.done + 1, w.total)) из \(w.total)").foregroundStyle(tokens.mutedColor).monospacedDigit().contentTransition(.numericText()) }
            }
            if let w = model.work, w.total > 1 { ProgressView(value: Double(w.done), total: Double(w.total)).progressViewStyle(ThickBar()) }
            if let w = model.work, w.total > 1 {
                Button(w.stopping ? "Останавливаю…" : "Остановить") { model.cancel() }
                    .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), height: 24))
                    .keyboardShortcut(.cancelAction).disabled(w.stopping).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .contain)
        .transition(.opacity)
    }

    private var title: String {
        switch model.busy {
        case .restore: "Возвращаю «\(model.work?.name ?? "")»"
        case .tool: "Удаляет \(model.level.tool?.name ?? "")"
        default: "Убираю «\(model.work?.name ?? "")»"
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
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Circle().fill(item.care.color).frame(width: 6, height: 6)
                    Text("\(item.what), \(Words.span(item.idle))").lineLimit(1)
                }
                .font(.system(size: 11)).foregroundStyle(tokens.mutedColor)
                if let git {
                    Label(git, systemImage: unsaved ? "exclamationmark.triangle.fill" : "arrow.triangle.branch").labelStyle(GitLabel())
                        .font(.system(size: 11)).foregroundStyle(unsaved ? tokens.inkColor : tokens.mutedColor).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                if let advice { Text(advice.text).font(.system(size: 11)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Words.size(item.bytes)).font(.system(size: 13)).foregroundStyle(marked ? tokens.inkColor : tokens.mutedColor)
                if item.shares { Text("даст \(item.frees < 1_000_000 ? "0" : Words.size(item.frees))").font(.system(size: 11)).foregroundStyle(tokens.mutedColor) }
            }
            .monospacedDigit().fixedSize()
            Button("Внутрь", systemImage: "chevron.forward", action: enter)
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Открыть содержимое, ⌘↓")
                .opacity(item.opens ? 1 : 0).disabled(!item.opens).accessibilityHidden(!item.opens)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .help("\(Words.since(item)). \(item.after)\(item.shares ? " Освободит \(Words.frees(item.frees)): часть файлов — клоны и делит место с другими." : "")\(git.map { " \($0)." } ?? "")\(advice.map { " " + $0.text } ?? "")")
    }
}

/// The sign close to the first line.
struct GitLabel: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) { c.icon.font(.system(size: 9)); c.title }
    }
}

/// The icon Finder shows, or a symbol for what is not one file or folder of its own.
struct Icon: View {
    let item: Item
    @Environment(\.tokens) private var tokens
    var body: some View {
        Group {
            if item.order == nil, item.parts.isEmpty, !item.fixed { Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable() }
            else { Image(systemName: item.symbol).foregroundStyle(tokens.mutedColor) }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

struct ThingMenu: View {
    let model: Model
    let item: Item

    var body: some View {
        if item.opens { Button("Открыть содержимое") { Task { await model.enter(item) } }.disabled(!model.isIdle) }
        if item.placed { Button("Показать в Finder") { model.reveal(item) } }
        Button("Спросить \(model.agentName())…") { model.askAgent(item) }
        if model.reports[item.id]?.states.contains(where: \.canAsk) == true { Button("Сверить с сервером git") { Task { await model.askServer(item) } }.disabled(!model.isIdle) }
        Divider()
        Button(model.level.isMarked(item) ? "Снять отметку" : "Отметить") { model.toggle(item) }.disabled(model.level.sealed != nil || !model.isIdle || item.fixed)
        if model.level.pinned.contains(item.id) { Button("Убрать из списка") { model.unlist(item) }.disabled(!model.isIdle) }
    }
}
