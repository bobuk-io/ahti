import AhtiCore
import BobukUI
import BobukCore
import SwiftUI

extension EnvironmentValues {
    /// The colours of the chosen theme.
    @Entry var tokens = ThemeTokens(colors: ThemePreset.amber.colors(dark: false))
}

extension Care {
    var color: Color {
        switch self { case .regen: .green; case .app: .blue; case .own: .orange; case .unknown: .gray }
    }
}

struct ContentView: View {
    @Bindable var model: Model
    let theme: ThemeStore
    var settings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let tokens = theme.tokens
        VStack(spacing: 0) {
            main(tokens)
            tokens.lineColor.frame(height: 1)
            ShortcutFooter(hints, palette: theme.pickerPalette, settingsLabel: "Настройки", settingsHelp: "Настройки · ⌘,", onSettings: settings)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .themedSurface(theme)
        .environment(\.tokens, tokens)
        .confirmationDialog(model.level.tool?.question(model.level.marked.count) ?? "", isPresented: $model.asksTool) {
            Button("Удалить", role: .destructive) { Task { await model.cleanByTool() } }
            Button("Отменить", role: .cancel) {}
        } message: { Text(model.level.tool?.warning ?? "") }
        .confirmationDialog("Не всё сохранено в git", isPresented: Binding(get: { model.warning != nil }, set: { if !$0 { model.warning = nil } })) {
            Button("Всё равно убрать в Корзину", role: .destructive) { Task { await model.sweep(sure: true) } }
            Button("Снять с них отметки") { model.unmarkRisky() }
            Button("Отменить", role: .cancel) {}
        } message: { Text(warning) }
    }

    private var warning: String {
        let lines = model.warning?.lines ?? []
        return (lines.prefix(6) + (lines.count > 6 ? ["И ещё \(lines.count - 6)."] : [])).joined(separator: "\n")
    }

    private var hints: [ShortcutHint] {
        [.init("колесо", "масштаб"), .init("⌘↓", "внутрь")] + (model.levels.count > 1 ? [.init("⌘↑", "наверх")] : [])
            + [.init("пробел", "отметить"), .init("⌘⌫", model.level.tool == nil ? "в Корзину" : "удалить"), .init("⌘J", "агент")]
    }

    private func main(_ tokens: ThemeTokens) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                RuleBar(model: model)
                if let why = model.level.sealed { Label(why, systemImage: "lock").font(.system(size: 12)).foregroundStyle(tokens.mutedColor).padding(.bottom, 8) }
                ZStack {
                    MapView(model: model)
                        .id(model.levels.count)
                        .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                        .opacity(model.isReading ? 0.15 : 1)
                        .allowsHitTesting(model.isIdle)
                    if model.isReading { Reading(model: model) }
                    else if model.scanned, model.level.items.isEmpty {
                        ContentUnavailableView(model.levels.count == 1 ? "Больших вещей нет" : "Здесь пусто", systemImage: "circle.dashed")
                    }
                }
                .animation(still ? nil : .spring(duration: 0.35, bounce: 0), value: model.levels.count)
                tokens.lineColor.frame(height: 1)
                PathBar(model: model)
            }
            if model.showsList {
                tokens.lineColor.frame(width: 1)
                ThingsList(model: model).frame(width: 364)
            }
        }
    }
}

/// "Больше 1 ГБ и не трогали 6 месяцев": the rule in words, the same one the corner sets.
struct RuleBar: View {
    @Bindable var model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { rule; Spacer(minLength: 16); legend }
            HStack(spacing: 8) { rule; Spacer(minLength: 0) }
        }
        .lineLimit(1)
        .disabled(!model.isIdle)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var rule: some View {
        Text("Больше").fixedSize()
        Menu(Words.size(model.level.least)) {
            ForEach(model.level.scale.sizes, id: \.self) { n in Button(Words.size(n)) { model.level.least = n } }
        }
        .fixedSize()
        Text("и не трогали").fixedSize()
        Menu(Words.span(model.level.rest)) {
            ForEach(model.level.scale.ages, id: \.self) { n in Button(n == 0 ? "Любой срок" : Words.span(n)) { model.level.rest = n } }
        }
        .fixedSize()
    }

    /// The list says the kind of every thing in words, so a narrow window can do without.
    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(Care.allCases, id: \.self) { c in
                HStack(spacing: 4) {
                    Circle().fill(c.color).frame(width: 8, height: 8)
                    Text(Words.care(c)).font(.system(size: 12)).foregroundStyle(tokens.mutedColor).fixedSize()
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct Reading: View {
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(Words.size(model.count.bytes)).font(.system(size: 20, weight: .semibold)).monospacedDigit()
            Text(title).foregroundStyle(tokens.mutedColor).monospacedDigit()
            if case .look = model.busy { Button("Остановить") { model.cancel() }.buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette())).keyboardShortcut(.cancelAction) }
        }
    }

    private var title: String {
        let files = Words.plural(model.count.files, "файл", "файла", "файлов")
        if case .look(let name) = model.busy { return "Открываю «\(name)», \(files)" }
        return "Смотрю диск, \(files)"
    }
}

/// Where one is, as in Finder; every step leads back.
struct PathBar: View {
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.levels.enumerated()), id: \.offset) { n, level in
                if n > 0 { Image(systemName: "chevron.forward").font(.system(size: 9)).foregroundStyle(tokens.mutedColor).accessibilityHidden(true) }
                let last = n == model.levels.count - 1
                Button { model.up(to: n) } label: {
                    Label(level.folder?.name ?? "Mac", systemImage: n == 0 ? "desktopcomputer" : "folder").lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(last ? tokens.inkColor : tokens.mutedColor)
                .disabled(last || !model.isIdle)
            }
            Spacer(minLength: 12)
            if model.adding > 0 {
                ProgressView().controlSize(.mini)
                Text("Измеряю добавленное: осталось \(model.adding)").foregroundStyle(tokens.mutedColor).monospacedDigit()
            } else if let left = model.learning, !model.isReading {
                ProgressView().controlSize(.mini)
                Text(left > 0 ? "Уточняю, сколько освободится: осталось \(left)" : "Уточняю").foregroundStyle(tokens.mutedColor).monospacedDigit()
                    .help("Ищу клоны: файлы, которые делят место с другими. Потом отмечу то, что можно убрать.")
            }
            else if model.asking > 0, !model.isReading {
                ProgressView().controlSize(.mini)
                Text("Спрашиваю git: осталось \(model.asking)").foregroundStyle(tokens.mutedColor).monospacedDigit()
            }
            if model.level.restBytes > 0, model.level.folder != nil {
                Text(rest).foregroundStyle(tokens.mutedColor)
            }
            if model.closed > 0 {
                Button("\(Words.plural(model.closed, "папка закрыта", "папки закрыты", "папок закрыто")). Дать доступ") { model.openAccess() }
                    .buttonStyle(.plain).foregroundStyle(tokens.linkColor).help("Системные настройки, «Полный доступ к диску»")
            }
        }
        .lineLimit(1)
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(height: 32)
    }

    private var rest: String {
        let size = Words.size(model.level.restBytes)
        if let rest = model.level.remainder { return "\(rest): \(size)" }
        return model.level.restCount > 0 ? "Ещё \(size) мелочи" : "Ещё \(size) не показано"
    }
}

/// The background is read in `body`, or it would keep the colours the window was opened with.
struct SettingsRoot: View {
    let theme: ThemeStore
    let preferences: AgentChatPreferences
    var asksAgent = true
    var body: some View {
        VStack(spacing: 0) { ScrollView { SettingsView(theme: theme, preferences: preferences, asksAgent: asksAgent) } }.themedSurface(theme)
    }
}

struct SettingsView: View {
    let theme: ThemeStore
    let preferences: AgentChatPreferences
    /// The previews start no agent.
    var asksAgent = true
    @State private var key = ""
    @State private var note = ""

    var body: some View {
        let tokens = theme.tokens, quiet = QuietButtonStyle(palette: theme.pickerPalette)
        VStack(alignment: .leading, spacing: 20) {
            ThemeSettingsSection(theme: theme, title: "Оформление")
            ThemedSection("Агент", tokens: tokens) {
                AgentSettingsSection(preferences: preferences, tokens: tokens, showsSandbox: false, autoProbe: asksAgent)
                Text("Пока модель и Effort не выбраны, Ahti берёт младшую модель (Luna у Codex, Haiku у Claude, Flash у Gemini) и Low. Агент работает в песочнице: менять файлы на диске и читать ваши документы, проекты и ключи она не даёт. Разговор идёт через ваш аккаунт у агента.")
                    .font(.system(size: 12)).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
            }
            ThemedSection("Jev", tokens: tokens) {
                SecureField("Ключ", text: $key, prompt: Text(JevKey.fromShell == nil ? "Вставьте ключ" : "Взят из TYPESAFE_API_KEY")).textFieldStyle(.roundedBorder).labelsHidden()
                HStack {
                    Text(note).foregroundStyle(tokens.mutedColor)
                    Spacer()
                    Button("Удалить") { save("", "Ключ удалён.") }.buttonStyle(quiet)
                    Button("Сохранить") { save(key, "Ключ в Связке ключей.") }.buttonStyle(quiet).disabled(key.isEmpty)
                }
                Text("Jev называет непонятные папки, только когда вы его спросите. Ему уходят имя папки, имя папки над ней и до двенадцати имён внутри. Содержимое файлов, документы, загрузки, фото и видео не уходят.")
                    .font(.system(size: 12)).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .themedSurface(theme)
    }

    private func save(_ value: String, _ done: String) {
        do { try JevKey.save(value); key = ""; note = done } catch { note = error.localizedDescription }
    }
}
