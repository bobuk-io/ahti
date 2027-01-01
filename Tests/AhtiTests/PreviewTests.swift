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
        for (n, name) in [L("Android emulators"), L("Xcode simulators"), L("Simulator systems"), "Steam"].enumerated() {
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
        // On a busy Mac the first ones take their time.
        while m.work?.done != 2 { try await Task.sleep(for: .milliseconds(10)) }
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
        try await draw(SettingsView(theme: store, preferences: prefs, asksAgent: false), out, "settings-large", CGSize(width: 480, height: 1200), dark: false, scale: 1.6)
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
        // What a removed app has left, marked by hand: a folder and a cache.
        let left = m.level.items.filter { ["com.acme.render", "Homebrew"].contains($0.name) }
        m.level.items = left; m.level.least = 0; m.level.rest = 0
        for it in left { m.level.owners[it.id] = .removed("com.acme.render"); m.level.chosen[it.id] = it.care == .regen }
        try await list(m, out, "leftover")
    }

    /// A crowded map, the numbers and the warnings beside the button. Everything is invented, also when a
    /// made-up home folder is given.
    @Test func previewOfTheNamesAndTheSummary() async throws {
        guard let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] else { return }
        let narrow = CGSize(width: 860, height: 560)
        let m = try crowd(130)
        try await draw(m, out, "dense")
        m.selection = m.level.items[64].id
        try await draw(m, out, "dense-selected")
        try await draw(m, out, "dense-dark", dark: true)
        try await draw(m, out, "dense-narrow", narrow)
        try await draw(m, out, "dense-large", scale: 1.6)
        try await draw(m, out, "dense-narrow-large", narrow, scale: 1.6)
        let p = m.level.items[64]
        m.zoom(4, u: m.level.scale.x(p.idle), v: m.level.scale.y(p.bytes))
        try await draw(m, out, "dense-zoom")

        // The Trash: from what comes back to what git would lose.
        let r = try Repos(), t = r.model
        try r.home.file("Projects/site/a.txt", 10)
        if Repos.program != nil { try r.git("Projects/site", "init", "-q", "-b", "main"); try r.commit("Projects/site") }
        let kinds: [(String, Care, UInt64)] = [("DerivedData", .regen, 38), ("Xcode", .app, 14), ("com.acme.render", .unknown, 5), ("Holiday 2023.mov", .own, 8)]
        t.level.items = kinds.map { name, care, gb in
            var it = Item(name: name, path: "\(r.places.home)/\(name)", what: Words.care(care), after: "", care: care, bytes: gb * 1_000_000_000)
            it.idle = 200 + Int(gb) * 9; it.by = .opened
            return it
        }
        var site = try r.home.item("Projects/site", care: .own)
        site.name = "site"; site.what = "Project"; site.bytes = 2_000_000_000; site.frees = 1_100_000_000; site.idle = 420; site.tied = false
        t.level.items.append(site)
        for it in t.level.items { t.level.chosen[it.id] = false }
        try await list(t, out, "trash-0-nothing")
        for (n, it) in t.level.items.enumerated() {
            t.toggle(it)
            // Only asks git: the answer is a warning, and nothing moves.
            if it.id == site.id { await t.sweep(); #expect(t.warning != nil || Repos.program == nil); t.warning = nil }
            try await list(t, out, "trash-\(n + 1)-\(it.name.prefix(4))")
        }
        try await list(t, out, "trash-large", dark: true, scale: 1.6)
        #expect(t.swept.isEmpty && r.home.exists("Projects/site/a.txt"))

        // A program that deletes.
        let tool = try crowd(9)
        tool.level.tool = .simulators
        tool.level.items = tool.level.items.enumerated().map { n, it in var it = it; it.care = n % 2 == 0 ? .own : .regen; it.order = "id-\(n)"; return it }
        for it in tool.level.items { tool.level.chosen[it.id] = false }
        tool.step(1)
        try await draw(tool, out, "tool-nothing")
        tool.level.items.prefix(3).forEach(tool.toggle)
        try await draw(tool, out, "tool")
        try await list(tool, out, "tool-large", scale: 1.6)

        // The build cache of a made-up Docker: beside Docker's disk, marked, and gone.
        let d = try FakeDocker(try Home()), disk = "Library/Containers/com.docker.docker"
        try d.home.file("\(disk)/Data/Docker.raw", 210_000_000)
        try d.socket(); try d.says("12.5GB"); try d.says("0B", "after")
        d.env = ["DOCKER_HOST": "unix://\(d.home.places.home)/\(FakeDocker.own)"]
        let docker = Model(places: d.places, remover: Remover(places: d.places), key: { "" })
        await docker.scan(); await docker.learned()
        docker.level.items = docker.level.items.map { var it = $0; if it.path.hasSuffix(disk) { it.bytes = 64_000_000_000; it.idle = 95 }; return it }
        docker.level.rest = 30
        try await draw(docker, out, "docker-map")
        await docker.enter(try #require(docker.level.items.first { $0.path.hasSuffix(disk) }))
        try await draw(docker, out, "docker-disk")
        docker.up()
        await docker.enter(try #require(docker.level.items.first { $0.id == Docker.path }))
        docker.level.items.forEach(docker.toggle)
        try await draw(docker, out, "docker-cache")
        await docker.cleanByTool()
        try await list(docker, out, "docker-done")
    }

    /// Prepared scans: the first one, two that differ in every way, and a history with a broken file.
    @Test func previewOfWhatGrew() async throws {
        guard let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] else { return }
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" }), store = ScanHistory(folder: h.places.history)
        typealias Spot = Snapshot.Spot
        func thing(_ name: String, _ gb: Double) -> Spot { Spot(name: name, bytes: UInt64(gb * 1e9), thing: true) }
        func folder(_ name: String, _ kids: [Spot]) -> Spot { Spot(name: name, bytes: kids.reduce(0) { $0 + $1.bytes }, kids: kids) }
        func shot(_ day: Int, _ kids: [Spot], _ closed: [String]) -> Snapshot {
            Snapshot(at: 1_795_000_000_000 + day * 86_400_000, roots: [.init(path: h.places.home, spot: folder("home", kids)), .init(path: h.places.apps, spot: folder("apps", [thing("Xcode.app", day == 0 ? 11.2 : 14.1)]))],
                     gaps: closed.map { Gap(path: "\(h.places.home)/\($0)", why: .closed) })
        }
        func see(_ name: String, _ size: CGSize = CGSize(width: 640, height: 720), dark: Bool = false, shows: Bool = false, scale: Double = 1) async throws {
            m.history.refresh(); await m.history.done()
            try await draw(WhatGrewView(model: m, theme: theme(dark), shows: shows), out, "grew-" + name, size, dark: dark, scale: scale)
        }
        try await see("none")
        _ = store.save(shot(0, [thing("Holiday 2023.mov", 8.1), folder("Projects", [thing("old", 3.4), Spot(name: "site", bytes: 40_000_000)]), folder("Library", [folder("Caches", [thing("com.acme.render", 6), Spot(name: "pip", bytes: 120_000_000)])])], ["Documents", "Projects/old/secret"]))
        try await see("first", shows: true)
        _ = store.save(shot(9, [thing("Holiday 2023.mov", 8.1), folder("Projects", [thing("old", 5), folder("site", [thing("node_modules", 1.3)])]), folder("Library", [folder("Caches", [thing("com.acme.render", 2.2), thing("pip", 0.9)])]), thing("models", 18.5)], ["Documents"]))
        try await see("two")
        try await see("two-dark", dark: true, shows: true)
        try await see("narrow-large", CGSize(width: 520, height: 720), scale: 1.6)
        try Data("{".utf8).write(to: h.places.history.appendingPathComponent("scan-1796000000000-0123abcd.json"))
        try await see("broken", CGSize(width: 640, height: 900), shows: true)
        #expect(m.history.unreadable.count == 1 && m.history.growth?.changes.isEmpty == false)
    }

    /// Prepared groups: before the start, on the way, chosen, and after a removal that left some files where they were.
    @Test func previewOfDuplicates() async throws {
        guard let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] else { return }
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" }), d = m.duplicates
        func see(_ name: String, _ size: CGSize = CGSize(width: 1180, height: 780), dark: Bool = false, scale: Double = 1) async throws { try await draw(m, out, "duplicates-" + name, size, dark: dark, scale: scale) }
        m.show(.duplicates)
        try await see("start")
        var inode: UInt64 = 1
        func file(_ rel: String, _ mb: Double, day n: Int, shared: Bool = false, dark: Bool = false, links: UInt16 = 1) -> DuplicateFile {
            var st = stat(), ties = Ties()
            inode += 1
            (st.st_ino, st.st_size, st.st_blocks, st.st_nlink, st.st_mtimespec.tv_sec) = (inode, off_t(mb * 1e6), blkcnt_t(mb * 1e6 / 512), links, 1_795_000_000 - n * day)
            ties.add(disk: UInt64(mb * 1e6), own: shared ? 0 : UInt64(mb * 1e6), cloneID: 7, clones: shared ? 3 : 1, ino: inode, links: UInt32(links))
            return DuplicateFile(paths: ["\(h.places.home)/\(rel)"], state: FileState(st), ties: dark ? nil : ties)
        }
        let groups = [DuplicateGroup([file("Movies/Holiday 2023.mov", 8100, day: 900), file("Desktop/Holiday 2023 copy.mov", 8100, day: 40), file("Documents/Archive/From the old Mac/Videos/A rather long name of the same holiday film.mov", 8100, day: 910)]),
                      DuplicateGroup([file("Downloads/backup.zip", 640, day: 12), file("Documents/backup.zip", 640, day: 300, links: 2)]),
                      DuplicateGroup([file("Pictures/scan.tiff", 95, day: 5, shared: true), file("Pictures/scan 2.tiff", 95, day: 4, shared: true)]), DuplicateGroup([file("Music/take.wav", 52, day: 77, dark: true), file("Music/take-1.wav", 52, day: 70, dark: true)])]
        var count = DuplicateProgress.Count()
        (count.stage, count.files, count.checked, count.total, count.read) = (.comparing, 48_210, 5, 12, 21_400_000_000)
        count.skipped = Dictionary(uniqueKeysWithValues: DuplicateSkip.allCases.enumerated().map { ($1, [41_002, 1, 22, 5][$0 % 4]) })
        try await draw(DuplicateSearching(count: count) {}.frame(maxWidth: .infinity, maxHeight: .infinity).themedSurface(theme(false)).environment(\.tokens, theme(false).tokens), out, "duplicates-searching", CGSize(width: 860, height: 420), dark: false)
        d.finish(DuplicateResult(groups: groups, count: count), count)
        try await see("found")
        m.keep(.oldest); m.keep(.folder("\(h.places.home)/Music"))
        try await see("chosen")
        try await see("chosen-dark", dark: true)
        try await see("chosen-narrow-large", CGSize(width: 860, height: 780), scale: 1.6)
        // None of these files is there: every move is refused, for a file that stays and for one that goes.
        m.keep(.oldest)
        await m.removeMarked()
        #expect(m.swept.isEmpty && !d.choice.refusals.isEmpty)
        try await see("refused")
        d.finish(DuplicateResult(groups: [], count: count), count); m.note = nil
        try await draw(DuplicatesView(model: m, showsSkips: true).themedSurface(theme(false)).environment(\.tokens, theme(false).tokens), out, "duplicates-none", CGSize(width: 860, height: 760), dark: false)
    }

    /// Made-up apps, files and a Homebrew that only the picture needs: the list, what an app has, both questions, what went
    /// wrong, and what is not known. The words that a person decides by are checked too, with no folder for pictures as well.
    @Test func previewOfApplications() async throws {
        let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"], isEnglish = AppLanguage.code == "en"
        let h = try Home(), trash = h.trash, id = "com.acme.tidepool-studio", busy = h.root + "/apps/Lantern.app"
        let studio = try h.app("apps/Tidepool Studio.app", id), brewed = try h.app("apps/Copperline.app", "com.acme.copperline")
        try h.app("apps/Lantern.app", "com.acme.lantern"); try h.app("apps/Northwind Suite/Lantern.app", "com.acme.lantern-pro"); try h.app("home/Applications/An App With a Rather Long Name for a Narrow List.app", "com.acme.long")
        let torn = try h.app("apps/Torn Page.app", "com.acme.torn"), twice = try h.app("apps/Twofold.app", "com.acme.twofold")
        for rel in ["Preferences/\(id).plist", "Saved Application State/\(id).savedState/w", "Caches/\(id)/c", "Logs/\(id)/a.log", "Application Support/\(id)/projects/one", "Application Support/\(id).beta/x"] { try h.file("Library/\(rel)", 400_000) }
        try h.note("Library/Containers/\(id)", id); try h.file("Library/Containers/group.\(id)/x"); try h.file("Library/Preferences/com.acme.copperline.plist")
        // They share one brew, so the last of them says what it does.
        try h.cask("twofold", twice); try h.cask("twofold-beta", twice); try h.cask("copperline", brewed, script: "echo 'Error: Permission denied @ apply2files' >&2; exit 1")
        let m = Model(places: h.appPlaces, remover: Remover(places: h.appPlaces) { url in
            if url.path.hasSuffix("Caches/\(id)") { throw CocoaError(.fileWriteNoPermission) }
            // Several of its folders have one name.
            let to = URL(fileURLWithPath: "\(trash)/\(UUID().uuidString)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }, key: { "" }, mac: Mac(appName: { _ in nil }, runs: { _ in false }, running: { [Running(path: busy)] }, copies: { _ in [] })), s = m.applications
        func see(_ name: String, _ words: [String], absent: [String] = [], _ size: CGSize = CGSize(width: 1180, height: 780), dark: Bool = false, scale: Double = 1, kept: Bool = false) async throws {
            if let out {
                if kept { try await draw(ApplicationFacts(model: m, showsKept: true).padding(16).frame(minWidth: 420, maxHeight: .infinity, alignment: .top).themedSurface(theme(dark)).environment(\.tokens, theme(dark).tokens), out, "applications-" + name, size, dark: dark, scale: scale, wait: 350) }
                else { try await draw(m, out, "applications-" + name, size, dark: dark, scale: scale, wait: 350) }
            }
            guard isEnglish else { return }
            // What scrolls is not in the tree of a window that nobody sees, so it is read apart.
            let inner = VStack { if let q = s.question { ApplicationTerms(model: m, question: q) } else { ApplicationFacts(model: m) }; ForEach(s.shown) { ApplicationRow(app: $0, folder: ($0.path as NSString).deletingLastPathComponent) } }
            let said = try await spoken(ContentView(model: m, theme: theme(dark)), size) + spoken(inner.environment(\.tokens, theme(dark).tokens), CGSize(width: 700, height: 1400))
            for w in words { #expect(said.contains { $0.contains(w) }, "\(name): \(w)") }
            for w in absent { #expect(!said.contains { $0.contains(w) }, "\(name): \(w)") }
        }
        func choose(_ path: String) async { m.choose(application: path); await m.applicationsRead() }
        let narrow = CGSize(width: 860, height: 560)
        m.show(.applications); await m.applicationsRead()
        // Believable numbers for the pictures.
        for (n, app) in s.list.enumerated() { s.change(app.id) { $0.size = app.path == torn ? .unknown : .known([1_840_000_000, 96_000_000, 412_000_000, 7_300_000][n % 4]) } }
        // macOS takes a third of a second for the icon of an app that has just been made; the pictures wait for them.
        if out != nil { for app in s.list { _ = await IconStore.shared.image(for: .file(path: app.path)) } }
        try await see("list", ["Map", "Duplicates", "Applications", "Search by name", "By Name", "Lantern", "Northwind Suite", "Running", "Size unknown", "Choose an app", "one folder deeper"])
        await choose(studio)
        try await see("app", ["Tidepool Studio", "Path", "Not running", "Settings", "Caches and logs", "Data", "They stay unless you choose them.", "Other traces may remain.", "Not offered: 2", "Move to Trash…"])
        try await see("app-not-offered", [], CGSize(width: 840, height: 980), kept: true)
        m.toggle(.settings); m.toggle(.caches); m.toggle(.data)
        try await see("app-dark", ["nowhere else"], dark: true)
        try await see("app-narrow-large", ["Move to Trash…"], narrow, scale: 1.6)
        await m.removeMarked()
        let yes = ["Move “Tidepool Studio” to the Trash?", "can be put back", "Cancel", "Move to Trash", "~/Library/Preferences/\(id).plist"]
        try await see("question", yes)
        try await see("question-dark", yes, dark: true)
        try await see("question-narrow", yes, narrow)
        try await see("question-large", yes, CGSize(width: 1180, height: 980), scale: 1.6)
        try await see("question-narrow-large", ["Cancel", "Move to Trash"], narrow, scale: 1.6)
        await m.removeApplication(try #require(s.question)); await m.applicationsRead()
        #expect(s.report?.stayed.count == 1)
        try await see("done", ["“Tidepool Studio” is in the Trash", "Moved to the Trash: 6", "Stayed where they were: 1", "macOS did not allow it", "Put Back"])
        await choose(busy); await m.removeMarked()
        try await see("running", ["Close it yourself", "Try Again"])
        await choose(torn)
        try await see("unknown", ["Size unknown", "Nothing that surely belongs to this app alone."])
        await choose(twice)
        try await see("unclear", ["Unknown, so Ahti does not remove it.", "Several Homebrew installations claim it", "Way unknown"])
        #expect(!m.canRemoveMarked)
        await choose(brewed)
        try await see("brew", ["Homebrew installed it as “copperline”", "That cannot be undone.", "Uninstall with Homebrew…", "Ahti does not touch these"])
        await m.removeMarked()
        let command = ["Uninstall “Copperline” with Homebrew?", "It cannot be undone", "past the Trash", "brew uninstall --cask copperline", "Cancel", "Uninstall for Good"]
        try await see("brew-question", command, absent: ["can be put back"])
        try await see("brew-question-dark", command, dark: true)
        try await see("brew-question-narrow-large", ["Cancel", "Uninstall for Good"], narrow, scale: 1.6)
        await m.removeApplication(try #require(s.question)); await m.applicationsRead()
        try await see("brew-failed", ["Homebrew did not uninstall “Copperline”. Error: Permission denied @ apply2files. Ahti itself removed nothing."])
        #expect(FileManager.default.fileExists(atPath: brewed) && h.exists("Library/Preferences/com.acme.copperline.plist"))
    }

    /// Made-up processes: before the first answer, the first one, a full table, a search, and a failure. The words are checked
    /// with no folder for pictures too.
    @Test func previewOfProcesses() async throws {
        let out = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"], isEnglish = AppLanguage.code == "en"
        let h = try Home(), fake = FakeProcesses(), m = Model(places: h.places, remover: h.remover, key: { "" }, processes: fake.monitor()), p = m.processes
        func see(_ name: String, _ words: [String], absent: [String] = [], _ size: CGSize = CGSize(width: 1180, height: 780), dark: Bool = false, scale: Double = 1) async throws {
            if let out { try await draw(m, out, "processes-" + name, size, dark: dark, scale: scale, wait: 350) }
            guard isEnglish else { return }
            // The rows scroll, so they are read apart.
            let said = try await spoken(ContentView(model: m, theme: theme(dark)), size) + spoken(VStack { ForEach(p.shown) { ProcessRow(process: $0) } }.environment(\.tokens, theme(dark).tokens), CGSize(width: 700, height: 1400))
            for w in words { #expect(said.contains { $0.contains(w) }, "\(name): \(w)") }
            for w in absent { #expect(!said.contains { $0.contains(w) }, "\(name): \(w)") }
        }
        let narrow = CGSize(width: 860, height: 560), long = "com.acme.tidepool-studio.background-rendering-service.helper (Renderer, second window)"
        func list(_ step: Double) -> [ProcessReading] {
            let all: [(String?, Double?, UInt64?)] = [("Tidepool Studio", 0.62, 1_840_000_000), ("swift-frontend", 7.49, 962_000_000), (long, 0.03, 412_000_000), ("launchd", nil, nil), ("WindowServer", nil, nil), (nil, nil, nil), ("Lantern", 0, 96_000_000), ("zsh", 0, 2_300_000), ("Copperline Helper", 1.999, 7_300_000), ("half-known", 0.2, nil)]
            return all.enumerated().map { n, it in FakeProcesses.process(Int32(n == 0 ? 99_998 : 310 + n * 37), it.0, it.1.map { 100 + $0 * step }, it.2) }
        }
        m.show(.processes)
        try await see("waiting", ["Map", "Duplicates", "Applications", "CPU and Memory", "Reading the processes…"])
        fake.say(.success(list(0))); p.isSeen = true
        try await until { fake.sleeping == 1 }
        try await see("first", ["Search by name", "First measurement at", "CPU comes with the next one.", "CPU Measuring…, RSS 1.8 GB"])
        // Somebody new has come meanwhile.
        fake.say(.success(list(1) + [FakeProcesses.process(70_001, "just-started", 0.4, 31_000_000)])); fake.pass()
        try await until { fake.reads == 2 && fake.sleeping == 1 }
        let words = ["Sort by CPU, highest first", "Sort by resident memory (RSS), highest first", "Measured at", "100% is one core", "do not add up to the memory in use", "numbers of 4 processes", "to the map"]
        try await see("table", words + ["swift-frontend, PID 347, CPU 374.5%, RSS 962 MB", "launchd, PID 421, CPU Not available, RSS Not available", "Name not available", "just-started, PID 70001, CPU Measuring…", "zsh, PID 569, CPU 0.0%", long], absent: ["First measurement", "Move to Trash"])
        try await see("table-dark", words, dark: true)
        try await see("narrow", words, narrow)
        try await see("narrow-large", words, narrow, scale: 1.6)
        try await see("narrow-large-dark", words, narrow, dark: true, scale: 1.6)
        p.order = .rss; p.query = "help"
        #expect(p.shown.map(\.name) == [long, "Copperline Helper"])
        try await see("search", ["Processes · 2"].map { $0.uppercased() })
        p.query = "nobody at all"
        try await see("nobody", ["No process has such a name"])
        fake.say(.failure(ProcessFailure(code: 12))); fake.pass()
        try await until { p.failure != nil }
        try await see("failure", ["No measurement", "macOS gave no list of processes (error 12).", "The old numbers are hidden."], absent: ["swift-frontend", "No process has such a name", "PROCESSES · "])
        try await see("failure-narrow-large-dark", ["No measurement"], narrow, dark: true, scale: 1.6)
        p.stop()
    }

    /// Every label and text that an assistive program would read in the window.
    func spoken(_ root: some View, _ size: CGSize) async throws -> [String] {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: root.environment(\.accessibilityEnabled, true).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        func value(_ name: String, _ o: NSObject) -> Any? { let s = NSSelectorFromString(name); return o.responds(to: s) ? o.perform(s)?.takeUnretainedValue() : nil }
        func all(_ o: NSObject, _ depth: Int = 0) -> [NSObject] { depth > 40 ? [] : [o] + (value("accessibilityChildren", o) as? [NSObject] ?? []).flatMap { all($0, depth + 1) } }
        return all(host).flatMap { o in ["accessibilityLabel", "accessibilityValue", "accessibilityTitle", "accessibilityPlaceholderValue"].compactMap { value($0, o) as? String } }
    }

    /// Heaps of things with long and short names, a few of them clones, some at one and the same place.
    func crowd(_ n: Int) throws -> Model {
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        let names = ["DerivedData", "target", "node_modules", "com.example.a-long-name-of-some-cache", "Old project", "uv", "Android emulator Pixel", "models", "Backup of an old telephone", "Homebrew"]
        var dice = Dense.Dice(s: 3)
        m.level.items = (0..<n).map { i in
            let a = dice.roll(), b = dice.roll(), heap = i % 4
            var it = Item(name: "\(names[i % names.count]) \(i)", path: "\(h.places.home)/\(i)", what: "Folder", after: "Downloads or builds again.", care: Care.allCases[i % 7 == 0 ? 3 : i % 5 == 0 ? 2 : i % 3 == 0 ? 1 : 0], bytes: 0)
            let size = heap == 0 ? 0.4 + a * 60 : [1.2, 6, 28][heap - 1] * (0.75 + a * 0.5)
            it.bytes = UInt64((i % 11 == 10 ? 6 : size) * 1e9); it.frees = i % 9 == 4 ? it.bytes / 3 : it.bytes
            it.idle = i % 11 == 10 ? 240 : heap == 0 ? Int(b * 1000) : [90, 260, 520][heap - 1] + Int(b * 90)
            it.by = .opened; it.folder = true; it.opens = true
            return it
        }.sorted { $0.bytes > $1.bytes }
        return m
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
    func list(_ m: Model, _ out: String, _ name: String, dark: Bool = false, scale: Double = 1) async throws {
        let width = 364 * min(1.3, scale)
        try await draw(ThingsList(model: m).frame(width: width).themedSurface(theme(dark)).environment(\.tokens, theme(dark).tokens), out, "list-" + name, CGSize(width: width, height: 660), dark: dark, scale: scale)
    }

    func draw(_ m: Model, _ out: String, _ name: String, _ size: CGSize = CGSize(width: 1180, height: 720), dark: Bool = false, scale: Double = 1, wait: Int = 700) async throws {
        try await draw(ContentView(model: m, theme: theme(dark)), out, name, size, dark: dark, scale: scale, wait: wait)
    }

    func draw(_ root: some View, _ out: String, _ name: String, _ size: CGSize, dark: Bool, scale: Double = 1, wait: Int = 700) async throws {
        _ = NSApplication.shared
        let window = ChromeWindow(contentRect: NSRect(origin: .zero, size: ChromeMetrics.windowSize(forBody: size)), theme: theme(dark), leading: [StripButton(glyph: .back, label: "")],
                                  trailing: [StripButton(glyph: .reload, label: "")], showsTitle: true)
        window.title = "Ahti"
        window.setContent(root.environment(\.panelTextScale, scale))
        try await Task.sleep(for: .milliseconds(wait))
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        // What stands in a window must not make it taller than the person did.
        #expect(view.bounds.height <= ChromeMetrics.windowSize(forBody: size).height + 1, "\(name)")
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
        window.close()
    }
}
