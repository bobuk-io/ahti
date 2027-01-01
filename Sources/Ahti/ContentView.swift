import AhtiCore
import BobukUI
import BobukCore
import SwiftUI

extension EnvironmentValues {
    /// The colours of the chosen theme.
    @Entry var tokens = ThemeTokens(colors: ThemePreset.amber.colors(dark: false))
}

extension Care {
    /// The same in every theme, for on the map the colour alone tells the kinds apart. The theme has no role for a kind, and
    /// its success, link and warning inks run together: in Amber link is warning, in Rosé Pine it is success.
    var color: Color {
        switch self { case .regen: .green; case .app: .blue; case .own: .orange; case .unknown: .gray }
    }
}

struct ContentView: View {
    @Bindable var model: Model
    let theme: ThemeStore
    var settings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        let tokens = theme.tokens
        VStack(spacing: 0) {
            ModeBar(model: model)
            tokens.lineColor.frame(height: 1)
            switch model.mode {
            case .map: main(tokens)
            case .duplicates: DuplicatesView(model: model)
            case .applications: ApplicationsView(model: model)
            case .processes: ProcessesView(monitor: model.processes)
            }
            tokens.lineColor.frame(height: 1)
            ShortcutFooter(hints, palette: theme.pickerPalette, settingsLabel: L("Settings"), settingsHelp: L("Settings · ⌘,"), onSettings: settings)
                // The window is never narrower than this. Without it the hints ask for the height they would need
                // with no width at all, and the window cannot be made as low as it may be.
                .frame(minWidth: 600)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .themedSurface(theme)
        .environment(\.tokens, tokens)
        .confirmationDialog(model.level.tool?.question(model.level.marked.count) ?? "", isPresented: $model.asksTool) {
            Button(L("Delete"), role: .destructive) { Task { await model.cleanByTool() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(model.level.tool?.warning ?? "") }
        .confirmationDialog(model.warning?.builds == true ? L("Not everything marked can be made again") : L("Not everything is saved in git"), isPresented: Binding(get: { model.warning != nil }, set: { if !$0 { model.warning = nil } })) {
            Button(L("Move to Trash Anyway"), role: .destructive) { Task { await model.sweep(sure: true) } }
            Button(L("Unmark Them")) { model.unmarkRisky() }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(warning) }
    }

    private var warning: String {
        let lines = model.warning?.lines ?? []
        return (lines.prefix(6) + (lines.count > 6 ? [L("And \(lines.count - 6) more.")] : [])).joined(separator: "\n")
    }

    private var hints: [ShortcutHint] {
        if model.mode == .processes { return [.init("⌘↑", L("to the map"))] }
        if model.mode == .applications { return [.init("⌘⌫", L("remove…"), help: "\(L("Remove Application…")) ⌘⌫"), .init("⌘Z", L("put back")), .init("⌘↑", L("to the map"))] }
        if model.mode == .duplicates { return [.init("⌘⌫", L("to Trash"), help: "\(L("Move to Trash")), ⌘⌫"), .init("⌘Z", L("put back")), .init("⌘↑", L("to the map"))] }
        return [.init(L("wheel"), L("zoom")), .init("⌘↓", L("inside"))] + (model.levels.count > 1 ? [.init("⌘↑", L("up"))] : [])
            + [.init(L("space"), L("mark")), model.removal, .init("⌘J", L("agent"))]
    }

    private func main(_ tokens: ThemeTokens) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                RuleBar(model: model)
                if let why = model.level.sealed { Label(why, systemImage: "lock").scaledFont(size: 12).foregroundStyle(tokens.mutedColor).padding(.bottom, 8) }
                ZStack {
                    MapView(model: model)
                        .id(model.levels.count)
                        .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                        .opacity(model.isReading ? 0.15 : 1)
                        .allowsHitTesting(model.isIdle)
                    if model.isReading { Reading(model: model) }
                    else if model.scanned, model.level.items.isEmpty {
                        ContentUnavailableView(model.levels.count == 1 ? L("Nothing big here") : L("Empty"), systemImage: "circle.dashed")
                    }
                }
                .animation(still ? nil : .spring(duration: 0.35, bounce: 0), value: model.levels.count)
                tokens.lineColor.frame(height: 1)
                PathBar(model: model)
            }
            if model.showsList {
                tokens.lineColor.frame(width: 1)
                // Enlarged text needs more room, but the map stays the main thing.
                ThingsList(model: model).frame(width: 364 * min(1.3, max(1, scale)))
            }
        }
    }
}

extension Model.Mode {
    var title: String { switch self { case .map: L("Map"); case .duplicates: L("Duplicates"); case .applications: L("Applications"); case .processes: L("CPU and Memory") } }
    var help: String {
        switch self {
        case .map: L("Everything big by its size and age, ⌘1")
        case .duplicates: L("Find files with the same contents, ⌘D. Nothing is read before you start it.")
        case .applications: L("Remove apps and what they have left in your Library, ⌘U")
        case .processes: L("What the running processes take right now, ⌘P")
        }
    }
}

/// What the window shows. Always in the same place, so the way back is where the way there was.
struct ModeBar: View {
    let model: Model
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Model.Mode.allCases, id: \.self) { mode in
                let isOn = model.mode == mode
                Button(mode.title) { model.show(mode) }
                    .buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette(), prominent: isOn, height: 24))
                    .help(mode.help)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .disabled(!model.canShow(mode))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// "Bigger than 1 GB and not used for 6 months": the rule in words, the same one the corner sets.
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
        Text(L("Bigger than")).fixedSize()
        Menu(Amount.size(model.level.least)) {
            ForEach(model.level.scale.sizes, id: \.self) { n in Button(Amount.size(n)) { model.level.least = n } }
        }
        .fixedSize()
        Text(L("and not used for")).fixedSize()
        Menu(Amount.span(days: model.level.rest)) {
            ForEach(model.level.scale.ages, id: \.self) { n in Button(n == 0 ? L("Any time") : Amount.span(days: n)) { model.level.rest = n } }
        }
        .fixedSize()
    }

    /// The list says the kind of every thing in words, so a narrow window can do without.
    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(Care.allCases, id: \.self) { c in
                HStack(spacing: 4) {
                    Circle().fill(c.color).frame(width: 8, height: 8)
                    Text(Words.care(c)).scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize()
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
            Text(Amount.size(model.count.bytes)).scaledFont(size: 20, weight: .semibold).monospacedDigit()
            Text(title).scaledFont(size: 13).foregroundStyle(tokens.mutedColor).monospacedDigit()
            if case .look = model.busy { Button(L("Stop")) { model.cancel() }.buttonStyle(QuietButtonStyle(palette: tokens.pickerPalette())).keyboardShortcut(.cancelAction) }
        }
    }

    private var title: String {
        let files = L(model.count.files, "%@ file|%@ files")
        if case .look(let name) = model.busy { return L("Opening “\(name)”, \(files)") }
        return L("Reading the disk, \(files)")
    }
}

/// Where one is, as in Finder; every step leads back.
struct PathBar: View {
    let model: Model
    @Environment(\.panelTextScale) private var scale
    @Environment(\.tokens) private var tokens

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.levels.enumerated()), id: \.offset) { n, level in
                if n > 0 { Image(systemName: "chevron.forward").scaledFont(size: 9).foregroundStyle(tokens.mutedColor).accessibilityHidden(true) }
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
                Text(L("Measuring what was added: \(model.adding) left")).foregroundStyle(tokens.mutedColor).monospacedDigit()
            } else if let left = model.learning, !model.isReading {
                ProgressView().controlSize(.mini)
                Text(left > 0 ? L("Working out what comes free: \(left) left") : L("Working it out")).foregroundStyle(tokens.mutedColor).monospacedDigit()
                    .help(L("Looking for clones: files that share space with others. Then I mark what can go."))
            }
            else if model.asking > 0, !model.isReading {
                ProgressView().controlSize(.mini)
                Text(L("Asking git: \(model.asking) left")).foregroundStyle(tokens.mutedColor).monospacedDigit()
            }
            if model.level.restBytes > 0, model.level.folder != nil {
                Text(rest).foregroundStyle(tokens.mutedColor)
            }
            if model.closed > 0 {
                Button(L(model.closed, "%@ folder is closed. Allow access|%@ folders are closed. Allow access")) { model.openAccess() }
                    .buttonStyle(.plain).foregroundStyle(tokens.linkColor).help(L("System Settings, “Full Disk Access”"))
            }
        }
        .lineLimit(1)
        .scaledFont(size: 12)
        .padding(.horizontal, 16)
        .frame(height: 32 * max(1, scale))
    }

    private var rest: String {
        let size = Amount.size(model.level.restBytes)
        if let rest = model.level.remainder { return "\(rest): \(size)" }
        return model.level.restCount > 0 ? L("\(size) more in small things") : L("\(size) more not shown")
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
            ThemeSettingsSection(theme: theme, title: L("Appearance"))
            ThemedSection(L("Agent"), tokens: tokens) {
                AgentSettingsSection(preferences: preferences, tokens: tokens, showsSandbox: false, autoProbe: asksAgent)
                Text(L("Until you choose a model and effort, Ahti takes the small model (Luna for Codex, Haiku for Claude, Flash for Gemini) and Low. The agent works in a sandbox: it cannot change files on the disk or read your documents, projects and keys. The talk goes through your own account with the agent."))
                    .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
            }
            ThemedSection("Jev", tokens: tokens) {
                SecureField(L("Key"), text: $key, prompt: Text(JevKey.fromShell == nil ? L("Paste the key") : L("Taken from TYPESAFE_API_KEY"))).textFieldStyle(.roundedBorder).labelsHidden()
                HStack {
                    Text(note).scaledFont(size: 13).foregroundStyle(tokens.mutedColor)
                    Spacer()
                    Button(L("Delete")) { save("", L("The key is deleted.")) }.buttonStyle(quiet)
                    Button(L("Save")) { save(key, L("The key is in the Keychain.")) }.buttonStyle(quiet).disabled(key.isEmpty)
                }
                Text(L("Jev names unclear folders only when you ask. It gets the name of the folder, the name of the folder above it and up to twelve names inside. The contents of files, documents, downloads, photos and videos are not sent."))
                    .scaledFont(size: 12).foregroundStyle(tokens.mutedColor).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .themedSurface(theme)
    }

    private func save(_ value: String, _ done: String) {
        do { try JevKey.save(value); key = ""; note = done } catch { note = error.localizedDescription }
    }
}
