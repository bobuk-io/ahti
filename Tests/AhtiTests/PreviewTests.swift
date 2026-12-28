@testable import Ahti
@testable import AhtiCore
import AppKit
import BobukCore
import BobukUI
import SwiftUI
import Testing

/// `BOBUKKIT_PREVIEW_DIR=/tmp/x AHTI_HOME=… AHTI_APPS=… swift test --filter Preview` draws the window
/// to look at, without showing it.
@MainActor @Suite struct PreviewTests {
    @Test func preview() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["BOBUKKIT_PREVIEW_DIR"], env["AHTI_HOME"] != nil else { return }
        let m = Model(key: { "" })
        await m.scan()
        await m.learned()
        m.level.least = smallest
        m.level.rest = 30
        try await draw(m, out, "whole")
        try await draw(m, out, "whole-dark", dark: true)
        try await list(m, out, "whole")
        try await draw(m, out, "narrow", CGSize(width: 860, height: 560))
        try await looks(m, out)
        for (n, name) in ["Android emulators", "Xcode simulators", "Simulator systems", "Steam"].enumerated() {
            guard let it = m.level.items.first(where: { $0.name == name }) else { continue }
            await m.enter(it)
            m.level.items.prefix(1).forEach(m.toggle)
            try await draw(m, out, "kind-\(n)")
            try await list(m, out, "kind-\(n)")
            m.up()
        }
        guard let uv = m.level.items.first(where: { $0.name == "uv" }) else { return }
        await m.enter(uv)
        m.level.items.prefix(2).forEach(m.toggle)
        try await draw(m, out, "uv")
        try await list(m, out, "uv", dark: true)
        m.up()
        guard let sealed = m.level.items.first(where: { $0.name == ".ollama" }) else { return }
        await m.enter(sealed)
        try await draw(m, out, "sealed")
        try await list(m, out, "sealed")
    }

    @Test func previewOfTheRemoval() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["BOBUKKIT_PREVIEW_DIR"], env["AHTI_HOME"] == nil else { return }
        let h = try Home()
        let names = ["Homebrew", "com.spotify.client", "JetBrains", "Figma", "pip"]
        for n in names { try h.file("Library/Caches/\(n)/x") }
        // Never lands: the picture is taken on the way.
        let m = Model(places: h.places, remover: Remover(places: h.places) { url in
            if url.lastPathComponent == "JetBrains" { Thread.sleep(forTimeInterval: 3) }
            return url
        }, key: { "" })
        m.level.items = try names.enumerated().map { n, name in
            var it = try h.item("Library/Caches/\(name)")
            it.name = name; it.what = "Cache"; it.bytes = UInt64(9 - n) * 1_100_000_000; it.frees = it.bytes; it.idle = 200 + n * 90
            return it
        }
        let work = Task { await m.sweep() }
        try await list(m, out, "sweep")
        await work.value
        try await list(m, out, "swept")
    }

    @Test func previewOfSettingsAndTheChat() async throws {
        guard let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] else { return }
        let defaults = try #require(UserDefaults(suiteName: "io.bobuk.ahti.preview"))
        defer { defaults.removePersistentDomain(forName: "io.bobuk.ahti.preview") }
        let store = theme(false), prefs = AgentChatPreferences(defaults: defaults, defaultAgent: .codex)
        try await draw(SettingsView(theme: store, preferences: prefs, asksAgent: false), out, "settings", CGSize(width: 480, height: 1000), dark: false)
        let h = try Home(), adviser = Adviser(model: Model(places: h.places, remover: h.remover, key: { "" }), preferences: prefs, folder: h.dir.url) { throw CancellationError() }
        try await draw(AgentChatView(session: adviser.session, agent: "Codex", intro: Adviser.intro, emptyTitle: L("What shall we sort out?"), starters: Adviser.starters, tokens: store.tokens)
            .themedSurface(store), out, "chat", CGSize(width: 480, height: 580), dark: false)
    }

    /// Invented things: no disk is needed to look at the window.
    @Test func previewOfTheMap() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["BOBUKKIT_PREVIEW_DIR"], env["AHTI_HOME"] == nil else { return }
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        let all: [(String, Care, String, Double, Int)] = [("Xcode", .app, "App", 14, 240), ("DerivedData", .regen, "Xcode builds", 38, 210), ("Docker", .own, "Images and volumes", 64, 95),
            ("Android emulators", .regen, "Emulators", 27, 400), ("uv", .regen, "Python cache", 9.4, 30), ("ollama", .regen, "Models", 52, 310), ("Holiday 2023.mov", .own, "Video", 8.1, 900),
            ("npm", .regen, "Node cache", 3.2, 60), ("GarageBand", .app, "App", 2.4, 1000), ("target", .regen, "Rust build", 6.6, 220), ("com.acme.render", .unknown, "Folder", 5.2, 330),
            ("Old project", .own, "Project", 1.9, 640), ("Homebrew", .regen, "Cache", 1.4, 15), ("Figma", .app, "App", 1.1, 3), ("node_modules", .regen, "Packages", 1.2, 480), (".zcache", .unknown, "Folder", 2.8, 700)]
        m.level.items = all.map { name, care, what, gb, idle in
            var it = Item(name: name, path: "\(h.places.home)/\(name)", what: what, after: "Downloads or builds again.", care: care, bytes: UInt64(gb * 1e9))
            it.idle = idle; it.by = care == .app ? .opened : .changed; it.folder = true; it.opens = care != .app
            return it
        }.sorted { $0.bytes > $1.bytes }
        m.step(1); m.step(1)
        try await draw(m, out, "map")
        try await looks(m, out)
        try await list(m, out, "advice")
    }

    func looks(_ m: Model, _ out: String) async throws {
        m.take(Dictionary(m.level.listed.prefix(4).enumerated().map { n, it in
            (it.id, Advice(kind: n == 1 ? .own : .cache, drop: n != 1, why: n == 1 ? "looks like a project in work" : "the next build makes it again", by: "Codex")) }) { a, _ in a })
        try await draw(m, out, "advice")
        // Young things that the person told the agent to remove.
        let young = m.level.items.filter { !m.level.isInside($0) && $0.care != .app }.prefix(3)
        m.take(Dictionary(uniqueKeysWithValues: young.map { ($0.id, Advice(kind: .cache, drop: false, why: "an old build", by: "Codex", asked: true)) }))
        m.choose(Dictionary(uniqueKeysWithValues: young.map { ($0.id, true) }))
        try await draw(m, out, "chosen")
        try await draw(ThingRowsPreview(), out, "git", CGSize(width: 364, height: 420), dark: false)
        if let it = m.level.items.dropFirst(3).first {
            m.zoom(5, u: m.level.scale.x(it.idle), v: m.level.scale.y(it.bytes))
            try await draw(m, out, "zoom")
            m.zoom(8, u: 0.5, v: 0.5)
            try await draw(m, out, "zoom-deep", dark: true)
            m.level.lens = .whole
        }
    }

    func theme(_ dark: Bool) -> ThemeStore {
        let s = ThemeStore(defaults: UserDefaults(suiteName: "io.bobuk.ahti.preview")!, defaultPreset: .amber, appliesToApplication: false)
        s.appearance = dark ? .dark : .light
        return s
    }

    /// Rows with what git says.
    struct ThingRowsPreview: View {
        var body: some View {
            var w = GitState(root: "/h/wave1"); w.main = "/h/tao"; w.branch = "wave1-apple"; w.commits = true; w.remote = "github.com/acme/tao"; w.ahead = 3
            var d = w; d.changed = 4; d.new = 2
            var p = GitState(root: "/h/old"); p.branch = "main"; p.commits = true
            var q = p; q.remote = "github.com/acme/site"
            let rows: [(String, GitState)] = [("wave1-apple", w), ("wave1-server", d), ("old", p), ("site", q)]
            return VStack(spacing: 0) {
                ForEach(rows, id: \.0) { name, s in
                    let it = Item(name: name, path: "/h/\(name)", what: "Folder", care: .own, bytes: 6_100_000_000)
                    ThingRow(item: it, marked: s.risks().isEmpty, locked: false, git: s.text(), unsaved: !s.risks().isEmpty, toggle: {}, enter: {})
                }
            }
        }
    }

    /// The list alone, at its own height.
    func list(_ m: Model, _ out: String, _ name: String, dark: Bool = false) async throws {
        try await draw(ThingsList(model: m).themedSurface(theme(dark)).environment(\.tokens, theme(dark).tokens), out, "list-" + name, CGSize(width: 364, height: 660), dark: dark)
    }

    func draw(_ m: Model, _ out: String, _ name: String, _ size: CGSize = CGSize(width: 1180, height: 720), dark: Bool = false) async throws {
        try await draw(ContentView(model: m, theme: theme(dark)), out, name, size, dark: dark)
    }

    func draw(_ root: some View, _ out: String, _ name: String, _ size: CGSize, dark: Bool) async throws {
        _ = NSApplication.shared
        let window = ChromeWindow(contentRect: NSRect(origin: .zero, size: ChromeMetrics.windowSize(forBody: size)), theme: theme(dark), leading: [StripButton(glyph: .back, label: "")],
                                  trailing: [StripButton(glyph: .reload, label: "")], showsTitle: true)
        window.title = "Ahti"
        window.setContent(root)
        try await Task.sleep(for: .milliseconds(700))
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        window.close()
    }
}
