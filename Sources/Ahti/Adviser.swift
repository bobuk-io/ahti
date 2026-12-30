import AhtiCore
import AppKit
import BobukCore
import BobukUI
import SwiftUI

/// The chat with an ACP agent (Codex, Claude…) about what stands on the map. Its words go beside the
/// things; what the person tells it to choose it adds to the list and marks. The removal stays with
/// the person.
@MainActor final class Adviser {
    let model: Model
    let preferences: AgentChatPreferences
    private(set) var session: AgentChatSession!
    private var window: AgentChatWindowController?
    /// The last list the agent got; its numbers in the answer mean this one.
    private var sheet = Advisor.Sheet()
    private var inside: [Item.ID: [String]] = [:]
    /// What the app could not do from the last answer; the agent hears it with the next question.
    private var refused = ""
    /// Things named by path, on their way to the map.
    private(set) var adding: Task<Void, Never>?
    private let folder: URL

    /// The tests bring their own agent.
    init(model: Model, preferences: AgentChatPreferences? = nil, folder: URL? = nil, client: (@MainActor () throws -> ACPClient)? = nil) {
        self.model = model
        let preferences = preferences ?? AgentChatPreferences(defaultAgent: .codex)
        let folder = folder ?? URL.applicationSupportDirectory.appending(path: "Ahti/agent", directoryHint: .isDirectory)
        self.preferences = preferences
        self.folder = folder
        session = AgentChatSession(
            makeClient: { [unowned self] in
                // A small model is enough here, unless the person has chosen another one.
                session.initialModel = preferences.model ?? Advisor.small[preferences.agent.id]
                session.initialEffort = preferences.effort ?? Advisor.effort
                if let client { return try client() }
                return ACPClient(launch: try Advisor.launch(preferences.agent, in: folder))
            },
            preparePrompt: { [unowned self] text in later(text) },
            displayReply: { [unowned self] reply in take(reply) },
            idleTimeout: .seconds(600),
            prepareFirstPrompt: { [unowned self] text, before in first(text, before) })
    }

    // MARK: What it is told

    private func fresh(_ text: String, _ before: String = "") -> Advisor.Sheet {
        let level = model.level
        return Advisor.sheet(level.items, marked: Set(level.marked.map(\.id)), inside: inside, reports: model.reports, homes: model.homes, places: model.places, room: Advisor.room(text, before))
    }
    private var place: String {
        guard let f = model.level.folder else { return "the whole Mac" }
        return "inside " + (model.places.rel(f.path).map { "~/" + $0 } ?? f.path)
    }

    private func first(_ text: String, _ before: [AgentChatSession.TranscriptEntry]) -> String {
        let said = before.suffix(6).map { ($0.isUser ? "Person: " : "You: ") + $0.text.prefix(500) }.joined(separator: "\n")
        sheet = fresh(text, said)
        refused = ""
        return Advisor.prompt(text, place: place, sheet: sheet, before: said, first: true)
    }

    private func later(_ text: String) -> String {
        let now = fresh(text, refused), refused = refused
        self.refused = ""
        if now == sheet, refused.isEmpty { return Advisor.prompt(again: text) }
        sheet = now
        return Advisor.prompt(text, place: place, sheet: now, refused: refused, first: false)
    }

    /// Looks into the unknown folders of this level ahead of the question.
    func look() async {
        let items = model.level.items, places = model.places
        inside = await offMain { Advisor.inside(items, places) }
    }

    // MARK: What it says

    private func take(_ reply: String) -> String {
        let got = Advisor.read(reply, sheet, by: preferences.agent.name)
        guard !got.isEmpty else { return got.shown }
        var marks = got.marks, list = got.list, advice = got.advice, new: [Advisor.Answer.Addition] = [], no: [(String, String)] = []
        for var a in got.add {
            switch Named.find(a.path, model.places) {
            case .no(let why): no.append((a.path, why))
            case .path(let path) where model.isOnMap(path):
                advice[path] = a.advice
                list.insert(path)
                if a.mark { marks[path] = true }
            case .path(let path):
                if let up = model.holder(of: path) { no.append((a.path, L("Lies inside “\(up.name)”"))); continue }
                a.path = path
                // Of two folders, one in the other, the outer one is enough.
                if new.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) { continue }
                new.removeAll { $0.path.hasPrefix(path + "/") }
                new.append(a)
            }
        }
        model.take(advice)
        let done = model.choose(marks, list: list)
        let on = done.filter { marks[$0.id] == true }, off = done.count - on.count, stuck = marks.count - done.count
        let own = on.filter { $0.care == .own }.map { Self.quote($0.name) }
        if !new.isEmpty {
            let before = adding, model = model
            adding = Task { await before?.value; await model.add(new) }
        }
        refused = no.prefix(20).map { "\($0.0.prefix(200)): \($0.1)" }.joined(separator: "\n")
        let drop = advice.values.filter { $0.drop && !$0.asked }.count
        let unsaved = model.unsaved(on)
        let notes = [
            on.isEmpty ? nil : L("Marked: \(on.count), \(Amount.size(on.reduce(0) { $0 + $1.bytes }))."),
            own.isEmpty ? nil : L("Personal among them: \(own.joined(separator: ", "))."),
            unsaved.projects.isEmpty ? nil : L("Not everything is saved in git: \(unsaved.projects.map(Self.quote).joined(separator: ", "))."),
            unsaved.builds.isEmpty ? nil : L("Not only a build: \(unsaved.builds.map(Self.quote).joined(separator: ", "))."),
            off == 0 ? nil : L("Marks taken away: \(off)."),
            stuck == 0 ? nil : L("Not marked: \(stuck). You can open these, but not remove them as a whole."),
            drop == 0 ? nil : L("In the list with the advice to remove, not marked: \(drop)."),
            new.isEmpty ? nil : L("Measuring and adding to the list\(new.allSatisfy(\.mark) ? L(" with a mark") : ""): \(new.map { Self.quote(($0.path as NSString).lastPathComponent) }.joined(separator: ", "))."),
            no.isEmpty ? nil : L("Not added: \(no.map { "\(Self.quote($0.0)) (\($0.1.prefix(1).lowercased() + $0.1.dropFirst()))" }.joined(separator: ", "))."),
            on.isEmpty && !new.contains(where: \.mark) ? nil : L("Check the list and press “Move to Trash”.")].compactMap { $0 }
        return [got.shown, notes.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Names come from the disk and the agent: shown as they are, never as Markdown.
    private static func quote(_ s: String) -> String { "`\(s.prefix(80).replacing(/[`\n\r]/, with: " "))`" }

    // MARK: The window

    static let starters = [L("Sort out the unclear things"), L("What can go without a loss?"), L("Mark old builds and caches")]
    static let intro = L("The agent gets names, folders, sizes, dates and the git state of what is on the map. Ahti never sends the contents of files. Say what to remove: the agent adds it to the list and marks it. It cannot delete anything, you press the button.")

    func open(about it: Item?, theme: ThemeStore, settings: @escaping () -> Void) {
        if window == nil {
            window = AgentChatWindowController(title: L("Sort Out with an Agent"), frameName: "Chat", intro: Self.intro, emptyTitle: L("What shall we sort out?"), starters: Self.starters,
                                               preferences: preferences, theme: theme, session: session, onSettings: settings)
        }
        Task { await look() }
        window?.show()
        if let it, session.draft.isEmpty { session.draft = L("What is “\(it.name)” and can it go?") }
    }

    func shutdown() async {
        if let window { await window.shutdown() } else { await session.shutdown() }
    }
}
