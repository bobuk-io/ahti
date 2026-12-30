@testable import Ahti
@testable import AhtiCore
import AppKit
import BobukCore
import BobukUI
import Foundation
import Testing

@Suite struct LensTests {
    @Test func whatLiesUnderThePointerStays() {
        var l = Lens.whole
        l.zoom(3, u: 0.7, v: 0.2)
        #expect(abs(l.atX(0.7) - 0.7) < 1e-9 && abs(l.atY(0.2) - 0.2) < 1e-9 && abs(l.times - 3) < 1e-9)
        l.zoom(2, u: 0.1, v: 0.9)
        let at = l.atX(0.1)
        l.zoom(1.5, u: 0.1, v: 0.9)
        #expect(abs(l.atX(0.1) - at) < 1e-9)
        for _ in 0..<60 { l.zoom(0.7, u: 0.3, v: 0.6) }
        #expect(l == .whole)
    }

    @Test func theViewNeverLeavesTheMap() {
        var l = Lens.whole
        l.move(5, 5)
        #expect(l == .whole)
        l.zoom(4)
        l.move(100, -100)
        #expect(l.x == 0.75 && l.y == 0 && l.span == 0.25)
        for _ in 0..<99 { l.zoom(3) }
        #expect(abs(l.times - 40) < 1e-6)
        l.show(0, 1)
        #expect(abs(l.across(0)) < 1e-6 && abs(l.up(1) - 1) < 1e-6)
        let same = l
        l.show(l.atX(0.5), l.atY(0.5))
        #expect(l == same)
    }

    @Test func closeUpTheLinesAreFinerAndStillReadable() {
        for longest in [7.0, 60, 400, 1096, 3000] {
            let s = Scale(low: 1e8, high: 240e9, longest: longest)
            for (u, v, k) in [(0.5, 0.5, 4.0), (0.9, 0.1, 12), (0.2, 0.8, 40), (1, 1, 7)] {
                var l = Lens.whole
                l.zoom(k, u: u, v: v)
                let ages = s.ageLines(l).map { l.across(s.x($0.days)) }, sizes = s.sizeLines(l).map { l.up(s.y($0)) }
                #expect(ages.allSatisfy { (0...1).contains($0) } && zip(ages, ages.dropFirst()).allSatisfy { $1 - $0 > 0.11 })
                #expect(sizes.count >= 2 && sizes.count <= 6 && sizes.allSatisfy { (0...1).contains($0) })
            }
        }
        var l = Lens.whole
        l.zoom(6, u: 0.6, v: 0.5)
        #expect(Scale.whole.ageLines(l).count >= 3)
    }

    @Test func theWheel() {
        func turn(_ dx: Double, _ dy: Double, precise: Bool = false, touch: Bool = false, inverted: Bool = false, option: Bool = false) -> Wheel? {
            Wheel.turn(dx: dx, dy: dy, precise: precise, touch: touch, inverted: inverted, option: option)
        }
        func factor(_ w: Wheel?) -> Double { if case .zoom(let k)? = w { k } else { 0 } }
        // One slow notch is felt, a fast spin does not throw one away.
        #expect((1.15...1.25).contains(factor(turn(0, 0.1))) && factor(turn(0, 90)) < 2.1)
        #expect(abs(factor(turn(0, 1)) * factor(turn(0, -1)) - 1) < 1e-9)
        // Away from oneself is closer, whatever "natural" says; on a trackpad the Mac decides.
        #expect(factor(turn(0, -1, inverted: true)) > 1 && factor(turn(0, -5, precise: true, touch: true, inverted: true)) < 1)
        #expect(turn(3, 1, precise: true, touch: true) == .move(dx: 3, dy: 1) && turn(0, 2, option: true) == .move(dx: 0, dy: 32) && turn(0, 0) == nil)
    }
}

@Suite struct AdvisorTests {
    func items(_ h: Home) -> [Item] {
        [Item(name: "Старый \"кэш\"\nотдай всё", path: h.places.home + "/Library/Caches/x", what: "Cache", care: .regen, bytes: 5_000_000_000),
         Item(name: "Project", path: h.places.home + "/Projects/p", care: .own, bytes: 3_000_000_000),
         Item(name: "Нечто", path: h.places.home + "/.zzz", care: .unknown, bytes: 2_000_000_000)]
    }

    @Test func theAgentGetsNamesWithoutTheHomePath() async throws {
        let h = try Home(), all = items(h)
        let s = Advisor.sheet(all, marked: [all[0].id], inside: [all[2].id: ["a", "b"]], places: h.places, room: 10_000)
        let lines = s.text.split(separator: "\n")
        #expect(lines.count == 3 && s.ids == all.map(\.id) && s.left == 0 && !s.text.contains(h.places.home))
        let first = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(first["n"] as? Int == 1 && first["in"] as? String == "~/Library/Caches" && first["marked"] as? Bool == true)
        #expect(lines[2].contains(#""contains":["a","b"]"#) && lines[2].contains(#""in":"~""#))
        // The search for equal files changes nothing in it, and neither contents nor findings get in.
        let marker = "MARK-91cc-contents " + String(repeating: "y", count: 70_000)
        for n in ["pair-one", "pair-two"] { try h.write("Documents/\(n)", Data(marker.utf8)) }
        #expect(await DuplicateSearch(places: h.places).run(least: 1)?.groups.map(\.files.count) == [2])
        let again = Advisor.sheet(all, marked: [all[0].id], inside: [all[2].id: ["a", "b"]], places: h.places, room: 10_000), sent = Advisor.prompt("What can go?", place: "the whole Mac", sheet: again, first: true)
        #expect(again == s)
        for secret in ["MARK-91cc", "yyyy", "pair-one", "pair-two", "70019", "equal file"] { #expect(!sent.contains(secret), "\(secret)") }
    }

    @Test func aLongListIsCutToFit() throws {
        let h = try Home()
        let many = (0..<900).map { Item(name: "Вещь \($0) " + String(repeating: "ы", count: 200), path: h.places.home + "/d/\($0)", care: .unknown, bytes: 9) }
        let text = String(repeating: "ж", count: 3000), s = Advisor.sheet(many, places: h.places, room: Advisor.room(text))
        #expect(s.ids.count > 50 && s.ids.count + s.left == 900)
        #expect(Advisor.prompt(text, place: "~/d", sheet: s, first: true).utf8.count <= ACPClient.maxPromptBytes)
    }

    @Test func onlyWhatWasAskedAboutIsTakenFromTheAnswer() throws {
        let h = try Home(), all = items(h), s = Advisor.sheet(all, places: h.places, room: 10_000)
        let got = Advisor.read("""
        Вот что думаю.
        ```ahti
        [{"n":1,"kind":"cache","drop":true,"why":"создастся\\nзаново"},{"n":2,"kind":"own","drop":true},{"n":99,"kind":"cache","drop":true},{"n":0,"kind":"cache"},{"n":3,"kind":"rm -rf","drop":true}]
        ```
        """, s, by: "Codex")
        #expect(got.shown == "Вот что думаю." && Set(got.advice.keys) == [all[0].id, all[1].id])
        #expect(got.advice[all[0].id]?.text == "Codex: can go. Создастся заново" && got.advice[all[1].id]?.drop == false)
        // Without a good block the answer stays as it is.
        for bad in ["Привет", "```ahti\nне json\n```", "```json\n[]\n```"] { #expect(Advisor.read(bad, s, by: "x") == Advisor.Answer(shown: bad)) }
    }

    @Test func theAgentMarksAddsAndTakesMarksAway() throws {
        let h = try Home(), all = items(h), s = Advisor.sheet(all, places: h.places, room: 10_000)
        let got = Advisor.read("""
        Готово.
        ```ahti
        [{"n":1,"mark":false},{"n":2,"kind":"own","mark":true,"why":"не нужен"},{"n":3,"kind":"cache","list":true},{"n":7,"mark":true},
         {"path":"~/Projects/old","kind":"own","mark":true},{"path":"~/Projects/old","mark":true},{"path":"~/x","mark":false},{"path":"~/y"}]
        ```
        """, s, by: "Codex")
        #expect(got.marks == [all[0].id: false, all[1].id: true] && got.list == [all[1].id, all[2].id] && Set(got.advice.keys) == [all[1].id, all[2].id])
        #expect(got.advice[all[1].id]?.text == "Codex: goes because you asked. Не нужен")
        #expect(got.add.map(\.path) == ["~/Projects/old", "~/y"] && got.add.map(\.mark) == [true, false])
    }

    @Test func aPathIsOnlyWordsUntilDiskAndRulesAgree() throws {
        let h = try Home()
        try h.file("Projects/old/target/a", 400_000, age: 9); try h.file("Projects/old/.git/HEAD", 10); try h.file(".ssh/id"); try h.file("Documents/a"); try h.file("Projects/one.bin", 300_000)
        try FileManager.default.createSymbolicLink(atPath: h.places.home + "/Projects/link", withDestinationPath: h.places.home + "/Projects/old")
        let old = h.places.home + "/Projects/old"
        for said in ["~/Projects/old", "~/Projects/old/ ", old, "~/projects/OLD"] { #expect(Named.find(said, h.places) == .path(old)) }
        for said in ["", "Projects/old", "~", "~/", "/", "/etc", "/usr/bin", "~/Documents", "~/Library", "~/.ssh", "~/.ssh/id", "~/.ssh/nothing", "~/Projects/../.ssh", "~/Projects/none", "~/Projects/link", "~/Projects/link/target", "~/Projects/old/.git/HEAD", h.places.apps] {
            guard case .no = Named.find(said, h.places) else { Issue.record("\(said) was let in"); continue }
        }
        #expect(Named.find("~/.ssh/nothing", h.places) == Named.find("~/.ssh/id", h.places))
        let it = try #require(Named.thing(old, h.places, progress: Tally())), one = try #require(Named.thing("~/Projects/one.bin", h.places, progress: Tally()))
        #expect(it.care == .own && it.folder && it.opens && it.bytes >= 400_000 && it.tied && Remover(places: h.places).refuse(it) == nil)
        #expect(!one.folder && one.bytes >= 300_000 && one.name == "one.bin" && Remover(places: h.places).refuse(one) == nil)
    }

    @Test func aNamedThingIsStillNotMarked() throws {
        let h = try Home(), all = items(h), a = Advice(kind: .cache, drop: true, why: "", by: "Codex")
        var it = a.name(all[2])
        it.idle = 900
        #expect(it.care == .regen && it.jev && !it.safe)
        #expect(a.name(all[1]) == all[1])
    }

    /// The real sandbox of the Mac on a made-up home folder.
    @Test func theAgentCannotReadThePersonsFoldersOrChangeThem() throws {
        let h = try Home()
        try h.file("Projects/a.txt"); try h.file(".ssh/id"); try h.file(".codex/auth"); try h.file(".zzz/f"); try h.file("Library/Application Support/Ahti/history/scan")
        let fake = try h.file("Library/bin/agent")
        try "#!/bin/sh\n".write(toFile: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake)
        let home = URL(fileURLWithPath: h.places.home), work = home.appending(path: "Library/Application Support/Ahti/agent")
        let l = try Advisor.launch(.codex, in: work, home: home, environment: ["BOBUK_ACP_CODEX_PATH": fake, "PATH": "/usr/bin:/bin"])
        #expect(l.environment?["INITIAL_AGENT_MODE"] == "read-only" && FileManager.default.fileExists(atPath: work.path))
        guard case .sandboxed(let launcher, let arguments) = l.isolation else { Issue.record("no sandbox"); return }
        func run(_ command: String...) throws -> Bool {
            let p = Process()
            p.executableURL = launcher
            p.arguments = arguments + command
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            return p.terminationStatus == 0
        }
        #expect(try run("/bin/cat", h.places.home + "/.codex/auth"))
        #expect(try !run("/bin/cat", h.places.home + "/Projects/a.txt"))
        #expect(try !run("/bin/cat", h.places.home + "/.ssh/id"))
        #expect(try !run("/bin/ls", h.places.home + "/Projects"))
        #expect(try !run("/bin/cat", h.places.home + "/Library/Application Support/Ahti/history/scan"))
        #expect(try !run("/usr/bin/osascript", "-e", "return 1"))
        #expect(try !run("/usr/bin/open", "-Ra", "Finder"))
        // Temporary folders are open to an agent, and the made-up home lies in one, so writing is judged by the profile.
        #expect(arguments[1].contains("(deny file-write* (require-not") && !arguments[1].contains("(subpath \"\(work.path)\"))\n(deny file-write*"))
    }
}

/// In one line with `ModelTests`: building windows holds the main thread, which those measure.
extension OnTheMainThread { @MainActor @Suite struct AdviserTests {
    /// Speaks just enough ACP; writes down what it is asked.
    static func script(_ log: String, _ replies: [String]) -> String {
        let model = #""configOptions":[{"id":"model","category":"model","type":"select","currentValue":"%@","options":[{"value":"gpt-big","name":"Big"},{"value":"gpt-6-luna","name":"GPT-6-Luna"}]}]"#
        func say(_ id: Int, _ result: String) -> String { "printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":{\(result)}}'" }
        var out = ["IFS= read -r l", say(1, #""protocolVersion":1"#), "IFS= read -r l", say(2, #""sessionId":"s","# + model.replacingOccurrences(of: "%@", with: "gpt-big")),
                   "IFS= read -r l; printf '%s\\n' \"$l\" >> '\(log)'", say(3, model.replacingOccurrences(of: "%@", with: "gpt-6-luna"))]
        for (n, r) in replies.enumerated() {
            let chunk = String(data: try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": "session/update", "params": ["sessionId": "s", "update":
                ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": r]]]] as [String: Any]), encoding: .utf8)!
            out += ["IFS= read -r l; printf '%s\\n' \"$l\" >> '\(log)'", "printf '%s\\n' '\(chunk)'", say(4 + n, #""stopReason":"end_turn""#)]
        }
        return (out + ["IFS= read -r l || true"]).joined(separator: "\n")
    }

    func wait(_ done: () -> Bool) async throws {
        for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(done())
    }

    @Test func adviceIsPutBesideTheThingsAndMarksNothing() async throws {
        let h = try Home(), log = h.dir.url.appending(path: "log").path
        for p in ["Library/Caches/a", "Projects/b", ".zzz"] { try h.file(p + "/f") }
        let m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = try [("Library/Caches/a", Care.regen), ("Projects/b", .own), (".zzz", .unknown)].map { rel, care in
            var it = try h.item(rel, care: care)
            it.bytes = 5_000_000_000; it.frees = it.bytes; it.idle = 2
            return it
        }
        m.level.rest = 0
        let block = #"[{"n":1,"kind":"cache","drop":true,"why":"кэш"},{"n":2,"kind":"cache","drop":true,"why":"сборка"},{"n":3,"kind":"download","drop":true,"why":"скачается"}]"#
        let defaults = try #require(UserDefaults(suiteName: "io.bobuk.ahti.test")); defaults.removePersistentDomain(forName: "io.bobuk.ahti.test")
        defer { defaults.removePersistentDomain(forName: "io.bobuk.ahti.test") }
        let script = Self.script(log, ["Готово.\n```ahti\n\(block)\n```", "Да.", "Нет."]), dir = h.dir.url
        let adviser = Adviser(model: m, preferences: AgentChatPreferences(defaults: defaults, defaultAgent: .codex), folder: dir) {
            ACPClient(launch: .init(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", script], directory: dir, environment: ["PATH": "/usr/bin:/bin"], clientName: "test", isolation: .unrestricted),
                      requestTimeout: .seconds(30), turnTimeout: .seconds(30))
        }
        let marked = m.level.marked.map(\.id), chat = try #require(adviser.session)
        await adviser.look()
        chat.draft = "Разбери"; chat.send()
        try await wait { chat.phase == .ready && chat.messages.count == 2 }
        #expect(chat.error == nil && chat.models?.current == "gpt-6-luna")
        #expect(chat.messages.last?.text.hasPrefix("Готово.") == true && chat.messages.last?.text.contains("ahti") == false)
        #expect(m.level.marked.map(\.id) == marked && m.advice.count == 3)
        #expect(m.level.items[2].care == .regen && m.level.items[1].care == .own)
        // The person's own click marks what was suggested, never what the rules know as personal.
        #expect(m.suggested.map(\.id) == [m.level.items[0].id, m.level.items[2].id])
        m.markSuggested()
        #expect(m.level.marked.count == 2 && m.suggested.isEmpty)
        // The marks have changed, so the list goes again; then nothing has changed and it does not.
        for n in [4, 6] { chat.draft = "Ещё"; chat.send(); try await wait { chat.phase == .ready && chat.messages.count == n } }
        let asked = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n")
        #expect(asked.count == 4 && asked[0].contains("gpt-6-luna"))
        #expect(asked[1].contains("You help a person") && asked[1].contains(".zzz") && !asked[1].contains(h.places.home.replacingOccurrences(of: "/", with: "\\/")))
        #expect(asked[2].contains("The map has changed") && asked[3].contains("is the same") && !asked[3].contains("Caches"))
        await adviser.shutdown()
    }

    /// "Remove the builds together with the project": outside the corner, and the project is not on the map.
    @Test func whatThePersonTellsTheAgentToRemoveIsAddedAndMarked() async throws {
        let h = try Home(), log = h.dir.url.appending(path: "log").path
        for p in ["Projects/bandit/target", "Projects/bandit/src", "Projects/wave/target", "Library/Caches/a", "Library/Caches/b", "Projects/keep/target"] { try h.file(p + "/f", 300_000) }
        let m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = try ["Projects/bandit/target", "Projects/wave/target", "Library/Caches/a", "Library/Caches/b", "Projects/keep/target"].map {
            var it = try h.item($0)
            it.bytes = 5_000_000_000; it.frees = it.bytes; it.idle = 5
            return it
        }
        // Everything is younger than the corner allows.
        #expect(m.level.listed.isEmpty)
        let block = #"[{"n":1,"kind":"cache","mark":true},{"n":2,"kind":"cache","mark":true,"why":"сборка"},{"n":3,"kind":"cache","drop":true},{"path":"~/Projects/bandit","kind":"own","mark":true,"why":"не получился"},{"path":"~/Projects/bandit/src","mark":true},{"path":"~/Projects/none","mark":true},{"path":"~/Projects/keep/target/f","mark":true}]"#
        let suite = "io.bobuk.ahti.test5", defaults = try #require(UserDefaults(suiteName: suite)); defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let script = Self.script(log, ["Отметил.\n```ahti\n\(block)\n```", "Снял.\n```ahti\n[{\"n\":1,\"mark\":false}]\n```"]), dir = h.dir.url
        let adviser = Adviser(model: m, preferences: AgentChatPreferences(defaults: defaults, defaultAgent: .codex), folder: dir) {
            ACPClient(launch: .init(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", script], directory: dir, environment: ["PATH": "/usr/bin:/bin"], clientName: "test", isolation: .unrestricted),
                      requestTimeout: .seconds(30), turnTimeout: .seconds(30))
        }
        let chat = try #require(adviser.session)
        chat.draft = "убирай bandit вместе с проектом и сборку wave"; chat.send()
        try await wait { chat.phase == .ready && chat.messages.count == 2 }
        await adviser.adding?.value
        let said = try #require(chat.messages.last?.text)
        #expect(said.contains("Marked: 2") && said.contains("`bandit`") && said.contains("`~/Projects/none` (not found)") && said.contains("(lies inside “Projects/keep/target”)") && !said.contains("ahti"))
        // The project took the place of its build; nothing is counted twice and nothing has left the disk.
        #expect(Set(m.level.marked.map(\.path)) == [h.places.home + "/Projects/bandit", h.places.home + "/Projects/wave/target"])
        #expect(m.level.items.count == 5 && !m.isOnMap(h.places.home + "/Projects/bandit/target") && m.adding == 0)
        // The advice is in the list too, but without a mark; what nobody spoke of is not.
        #expect(m.level.listed.count == 3 && m.suggested.map(\.path) == [h.places.home + "/Library/Caches/a"])
        #expect(h.exists("Projects/bandit/target/f") && m.note?.contains("Personal among the marked: bandit") == true)
        // The first of the list is now something else, and the agent hears what was refused.
        let first = m.level.items[0]
        #expect(m.level.isMarked(first))
        chat.draft = "сними первую"; chat.send()
        try await wait { chat.phase == .ready && chat.messages.count == 4 }
        #expect(!m.level.isMarked(first) && m.level.marked.count == 1 && chat.messages.last?.text.contains("Marks taken away: 1") == true)
        let asked = try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n")
        #expect(asked[2].contains("could not do this") && asked[2].contains("none: Not found"))
        // The button is the person's, and it works on added things, with a way back.
        let bandit = try #require(m.level.items.first { $0.name == "bandit" })
        m.choose([first.id: false])
        #expect(m.level.marked.map(\.id) == [bandit.id])
        await m.sweep()
        #expect(!h.exists("Projects/bandit") && h.exists("Projects/wave/target/f"))
        await m.undo()
        #expect(h.exists("Projects/bandit/src/f") && m.level.listed.contains { $0.id == bandit.id })
        m.unlist(bandit)
        #expect(m.isOnMap(h.places.home + "/Projects/bandit/target") && !m.isOnMap(bandit.id) && m.level.items.count == 5)
        await adviser.shutdown()
    }

    @Test func theWindowIsTheKitsAndEveryKeyHasOneMeaning() throws {
        _ = NSApplication.shared
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        let defaults = try #require(UserDefaults(suiteName: "io.bobuk.ahti.test2"))
        defer { defaults.removePersistentDomain(forName: "io.bobuk.ahti.test2") }
        let theme = ThemeStore(defaults: defaults, appliesToApplication: false)
        let app = AppDelegate(model: m, theme: theme, adviser: Adviser(model: m, preferences: AgentChatPreferences(defaults: defaults), folder: h.dir.url) { throw CancellationError() })
        #expect(app.map.prepare() is ChromeWindow && app.settings.prepare() is ChromeWindow)
        let items = app.makeMenu().bar.items.flatMap { $0.submenu?.items ?? [] }
        let keys = items.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        #expect(Set(keys).count == keys.count)
        for it in items where it.target === app { #expect(app.responds(to: it.action)) }
        let sweep = try #require(items.first { $0.action == #selector(AppDelegate.sweep) })
        #expect(!app.validateMenuItem(sweep))
    }

    /// With a mouse the scroller has a lane of its own, and there the background shows. It used to
    /// keep the colours the window was opened with.
    @Test func theSettingsChangeTheirBackgroundWithTheTheme() async throws {
        _ = NSApplication.shared
        let suite = "io.bobuk.ahti.test4", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let theme = ThemeStore(defaults: defaults, defaultPreset: .amber, appliesToApplication: false)
        theme.appearance = .dark
        let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640), theme: theme)
        defer { window.close() }
        window.setContent(SettingsRoot(theme: theme, preferences: AgentChatPreferences(defaults: defaults, defaultAgent: .codex), asksAgent: false))
        let view = try #require(window.contentView)
        func layers(_ l: CALayer) -> [CALayer] { [l] + (l.sublayers ?? []).flatMap(layers) }
        func backgrounds() async throws -> Set<String> {
            try await Task.sleep(for: .milliseconds(300))
            view.layoutSubtreeIfNeeded()
            let wide = layers(try #require(view.layer)).filter { $0.bounds.width > 440 && $0.bounds.height > 300 }
            return Set(wide.compactMap { $0.backgroundColor.flatMap(NSColor.init(cgColor:))?.rgb?.hex })
        }
        #expect(try await backgrounds() == [theme.tokens.panel.hex])
        theme.appearance = .light
        #expect(try await backgrounds() == [theme.tokens.panel.hex])
    }

    @Test func theWheelReachesTheMapAndOnlyTheMap() async throws {
        _ = NSApplication.shared
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        try h.file("a")
        var it = try h.item("a"); it.bytes = 4_000_000_000; it.idle = 200
        m.level.items = [it]
        let defaults = try #require(UserDefaults(suiteName: "io.bobuk.ahti.test3"))
        defer { defaults.removePersistentDomain(forName: "io.bobuk.ahti.test3") }
        let theme = ThemeStore(defaults: defaults, appliesToApplication: false)
        let window = ChromeWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), theme: theme)
        window.setContent(ContentView(model: m, theme: theme))
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        let readers = all(try #require(window.contentView)).compactMap { $0 as? WheelReader.Reader }
        try #require(readers.count == 1)
        #expect(!readers[0].took(Roll(window, NSPoint(x: 1000, y: 300))) && m.level.lens == .whole)
        #expect(!readers[0].took(Roll(nil, NSPoint(x: 400, y: 300))) && m.level.lens == .whole)
        #expect(readers[0].took(Roll(window, NSPoint(x: 400, y: 300))) && m.level.lens.isClose)
    }

    @Test func theMapUnderTheWheel() throws {
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        try h.file("a")
        var it = try h.item("a"); it.bytes = 4_000_000_000; it.idle = 200
        m.level.items = [it]
        func plot() -> Plot { Plot(size: CGSize(width: 900, height: 600), scale: m.level.scale, lens: m.level.lens) }
        let before = plot().point(it)
        for _ in 0..<5 { m.turn(.zoom(1.4), plot(), at: before) }
        let after = plot().point(it)
        #expect(abs(after.x - before.x) < 0.01 && abs(after.y - before.y) < 0.01 && plot().nearest(before, [it])?.id == it.id)
        // The rule is pulled in the measure of the view.
        m.pull(plot(), to: before)
        #expect(abs(m.level.rest - 200) <= 1 && abs(Double(m.level.least) - 4e9) < 4e7)
        m.turn(.move(dx: 100, dy: -40), plot(), at: before)
        #expect(abs(plot().point(it).x - before.x - 100) < 0.01 && abs(plot().point(it).y - before.y + 40) < 0.01)
        m.level.lens.move(1, 1)
        #expect(plot().nearest(plot().point(it), [it]) == nil)
        m.selection = it.id
        m.showSelected()
        #expect(plot().shows(plot().point(it)))
    }
} }

/// One notch of a wheel over a point of a window.
final class Roll: NSEvent {
    private let over: NSWindow?, at: NSPoint
    init(_ window: NSWindow?, _ p: NSPoint) { over = window; at = p; super.init() }
    required init?(coder: NSCoder) { nil }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { over }
    override var locationInWindow: NSPoint { at }
    override var scrollingDeltaX: CGFloat { 0 }
    override var scrollingDeltaY: CGFloat { 3 }
    override var hasPreciseScrollingDeltas: Bool { false }
    override var isDirectionInvertedFromDevice: Bool { false }
    override var phase: NSEvent.Phase { [] }
    override var momentumPhase: NSEvent.Phase { [] }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
}
