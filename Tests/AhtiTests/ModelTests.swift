@testable import Ahti
@testable import AhtiCore
import Foundation
import Testing

/// One after another: they share the main thread, and one of them measures it.
@Suite(.serialized) enum OnTheMainThread {}

extension OnTheMainThread { @MainActor @Suite struct ModelTests {
    func model(_ h: Home, uv: String? = nil) -> Model { Model(places: h.places, remover: h.remover, key: { "" }) }

    /// A level as if the scan had found `rels`; real sizes would need gigabytes.
    func shown(_ h: Home, _ rels: [String]) async throws -> Model {
        let m = model(h)
        m.level.items = try rels.map { rel in
            var it = try h.item(rel)
            it.bytes = 1_000_000; it.frees = 1_000_000; it.idle = 400
            return it
        }
        m.level.least = 0; m.level.rest = 0
        return m
    }

    @Test func fallingInAndComingBack() async throws {
        let h = try Home()
        try h.file("Library/Caches/tool/old/deep/a", 600_000)
        try h.file("Library/Caches/tool/new/b", 300_000)
        let m = try await shown(h, ["Library/Caches/tool"])
        await m.enter(m.level.items[0])
        #expect(m.levels.count == 2 && m.level.items.map(\.name) == ["old", "new"])
        #expect(m.level.marked.isEmpty && m.level.listed.count == 2)
        await m.enter(m.level.items[0])
        #expect(m.levels.count == 3 && m.level.items.map(\.name) == ["deep"])
        m.up()
        #expect(m.selected?.name == "old")
        m.up(to: 0)
        #expect(m.levels.count == 1 && m.selected?.name == "Library/Caches/tool")
        #expect(m.level.marked.count == 1)
        m.up()
        #expect(m.levels.count == 1)
    }

    @Test func aPartGoesFromInsideAndEveryLevelKnows() async throws {
        let h = try Home()
        try h.file("Library/Caches/tool/old/a", 600_000)
        try h.file("Library/Caches/tool/new/b", 300_000)
        let m = try await shown(h, ["Library/Caches/tool"])
        await m.enter(m.level.items[0])
        let old = m.level.items[0], before = try #require(m.level.folder?.bytes)
        m.toggle(old)
        #expect(m.canSweep)
        await m.sweep()
        #expect(!h.exists("Library/Caches/tool/old") && h.exists("Library/Caches/tool/new/b"))
        #expect(m.level.items.map(\.name) == ["new"])
        #expect(m.level.folder?.bytes == before - old.bytes && m.levels[0].items[0].bytes == 1_000_000 - old.bytes)
        // Undo works from another level too.
        m.up()
        await m.undo()
        #expect(h.exists("Library/Caches/tool/old/a") && m.levels[0].items.count == 1 && m.levels[0].items[0].bytes == 1_000_000)
        #expect(m.swept.isEmpty && m.note == "Everything is back.")
    }

    /// Real sizes, because the scan keeps nothing smaller.
    @Test func theMapComesFirstAndProposesOnlyWhatItKnows() async throws {
        let h = try Home(), old = Date.now.addingTimeInterval(-400 * 86_400)
        func path(_ n: String) -> String { "\(h.places.home)/Library/Caches/\(n)/x" }
        try h.file("Library/Caches/lone/x", 210_000_000); try h.file("Library/Caches/pair/x", 220_000_000)
        try FileManager.default.createDirectory(atPath: "\(h.places.home)/Library/Caches/twin", withIntermediateDirectories: true)
        try #require(clonefile(path("pair"), path("twin"), 0) == 0)
        for n in ["lone", "pair", "twin"] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path(n)) }
        // Builds: one is only a build, one holds a key, one was used six days ago. Git waits until it is let go.
        for (n, age) in [("clean", 7), ("key", 400), ("young", 6)] {
            try h.file("p/\(n)/target/x", 210_000_000, age: age); try h.file("p/\(n)/Cargo.toml", 1, age: 400)
        }
        try h.file("p/key/target/deploy/a-keypair.json", 1, age: 400); try h.file("p/.git/HEAD", 1)
        let go = "\(h.trash)/go"
        let git = try h.dir.executable("bin/git", script: "#!/bin/sh\nwhile [ ! -e '\(go)' ]; do sleep 0.05; done\ncase \"$1\" in rev-parse) pwd -P;; ls-files) ;; *) exit 1;; esac\n").path
        let m = Model(places: Places(home: h.places.home, apps: h.places.apps, git: git), remover: h.remover, key: { "" })
        func build(_ n: String) throws -> Item { try #require(m.level.items.first { $0.path.hasSuffix("/\(n)/target") }) }
        m.level.least = 0; m.level.rest = 0
        await m.scan()
        #expect(m.isIdle && m.level.items.count == 6 && !m.level.settled && m.learning == 6)
        #expect(m.level.marked.isEmpty && m.level.items.allSatisfy { !$0.tied && $0.frees == $0.bytes })
        // A choice made before the app knows stays what it is.
        func it(_ n: String) throws -> Item { try #require(m.level.items.first { $0.path.hasSuffix("/" + n) }) }
        m.toggle(try it("twin"))
        #expect(m.level.isMarked(try it("twin")))
        // All but git has answered: still nothing of its own.
        while m.level.items.contains(where: { !$0.tied }) { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!m.level.settled && m.level.marked.map(\.path) == [path("twin").replacing("/x", with: "")])
        try h.file("../trash/go", 1)
        await m.learned()
        let clean = try build("clean"), key = try build("key"), young = try build("young")
        #expect(m.level.isMarked(clean) && !m.level.isMarked(key) && !m.level.isMarked(young))
        #expect(m.gitText(clean) == nil && m.gitRisks(key) == ["keys that no build makes again: a-keypair.json"])
        #expect(m.level.settled && m.learning == nil && m.level.items.allSatisfy(\.tied))
        let lone = try it("lone"), pair = try it("pair"), twin = try it("twin")
        #expect(pair.frees == 0 && twin.frees == 0 && lone.frees == lone.bytes)
        #expect(m.level.isMarked(lone) && !m.level.isMarked(pair) && m.level.isMarked(twin))
        // The same after another reading; until all is known the app marks nothing of its own.
        m.toggle(lone); m.toggle(clean); m.toggle(key)
        await m.scan()
        #expect(Set(m.level.marked.map(\.path)) == [twin.path, key.path])
        m.toggle(key)
        // A removal in the middle of the learning says the truth and does not disturb it.
        await m.sweep()
        #expect(m.level.items.count == 5 && m.note?.contains("frees almost nothing") == true, "\(m.note ?? "")")
        await m.learned()
        #expect(m.level.settled && m.level.marked.isEmpty && m.level.items.allSatisfy(\.tied))
    }

    /// Real sizes again. Every cache would be marked by its age, were it not for the one whose app is gone.
    @Test func leftoverAppSelection() async throws {
        let h = try Home(), names = ["installed", "removed", "running", "unsure", "unavailable", "malformed", "ambiguous"]
        func rel(_ n: String) -> String { "Library/Containers/com.acme.\(n)/Data/Library/Caches" }
        for n in names {
            try h.file("\(rel(n))/x", 201_000_000, age: 400)
            if n == "malformed" { try h.file("Library/Containers/com.acme.\(n)/\(Owner.note)", 100) }
            else if n != "unavailable" { try h.note("Library/Containers/com.acme.\(n)", n == "ambiguous" ? "com.acme.other" : "com.acme.\(n)") }
        }
        let mac = Mac(appName: { $0 == "com.acme.installed" ? "Acme" : nil }, runs: { $0.contains("com.acme.running") }, installed: { $0 == "com.acme.unsure" ? nil : $0 == "com.acme.installed" })
        let m = Model(places: h.places, remover: h.remover, key: { "" }, mac: mac)
        m.level.least = 0; m.level.rest = 0
        func it(_ n: String) throws -> Item { try #require(m.level.items.first { $0.path == "\(h.places.home)/\(rel(n))" }) }
        await m.scan()
        #expect(m.level.items.count == names.count && m.level.marked.isEmpty)
        await m.learned()
        for n in names {
            #expect((m.leftoverText(try it(n)) != nil) == (n == "removed"), "\(n)")
            #expect(m.level.isMarked(try it(n)) == (n != "removed"), "\(n)")
        }
        // Only by hand, to the Trash and back.
        for n in names { m.toggle(try it(n)) }
        #expect(m.level.marked == [try it("removed")] && m.summary.risk == .leftover(1))
        await m.sweep()
        #expect(!h.exists(rel("removed")) && names.filter { h.exists(rel($0)) }.count == names.count - 1 && m.level.items.count == names.count - 1)
        await m.undo()
        let back = try it("removed")
        #expect(h.exists(rel("removed") + "/x") && m.leftoverText(back)?.contains("com.acme.removed") == true)
        await m.enter(back)
        #expect(m.level.items.count == 1 && m.level.items.allSatisfy { m.leftoverText($0) != nil } && m.level.marked.isEmpty)
    }

    /// Only asks macOS, about the Finder and about an app that nobody has made.
    @Test func macOSTellsAnAppThatIsThereFromOneThatIsNot() {
        #expect(Mac.live.installed("com.apple.finder") == true && Mac.live.installed("io.bobuk.ahti.nowhere") == false)
    }

    @Test func whatWasAddedStaysAfterReadingTheDiskAgain() async throws {
        let h = try Home()
        try h.file("Projects/p/target/f", 210_000_000, age: 400); try h.file("Projects/p/Cargo.toml", 10); try h.file("Projects/p/src/a", 1000)
        let m = model(h), p = h.places.home + "/Projects/p", advice = Advice(kind: .own, drop: false, why: "", by: "Codex", asked: true)
        await m.scan(); await m.learned()
        #expect(m.level.items.map(\.path) == [p + "/target"])
        await m.add([.init(path: p, mark: true, advice: advice)])
        #expect(m.level.items.map(\.path) == [p] && m.level.marked.map(\.path) == [p])
        await m.scan(); await m.learned()
        #expect(m.level.items.map(\.path) == [p] && m.level.marked.map(\.path) == [p] && m.level.items[0].tied)
        // Without a mark a thing only stands in the list.
        try h.file("Projects/q/a", 5000)
        await m.add([.init(path: h.places.home + "/Projects/q", mark: false, advice: advice)])
        #expect(m.level.listed.count == 2 && m.level.marked.map(\.path) == [p])
        m.unlist(m.level.items[1])
        #expect(m.level.items.map(\.path) == [p])
    }

    @Test func aSealedFolderIsOnlyForLooking() async throws {
        let h = try Home()
        try h.file(".ollama/models/blobs/x", 500_000)
        let m = try await shown(h, [".ollama"])
        await m.enter(m.level.items[0])
        #expect(m.level.sealed != nil && m.level.items.count == 1)
        m.toggle(m.level.items[0])
        #expect(m.level.marked.isEmpty && !m.canSweep)
        await m.enter(m.level.items[0])
        #expect(m.levels.count == 3)
    }

    @Test func aRefusalIsSaidAndUnmarked() async throws {
        let h = try Home()
        try h.file("Library/Caches/a/x"); try h.file("Library/Caches/b/x")
        let m = try await shown(h, ["Library/Caches/a", "Library/Caches/b"])
        try FileManager.default.removeItem(atPath: "\(h.places.home)/Library/Caches/b")
        await m.sweep()
        #expect(m.level.items.map(\.name) == ["Library/Caches/b"] && m.level.marked.isEmpty)
        #expect(m.note?.contains("No longer there") == true)
    }

    @Test func jevWithoutAKeySaysSo() async throws {
        let h = try Home()
        try h.file(".foo/x")
        let m = try await shown(h, [".foo"])
        m.level.items[0].care = .unknown
        await m.askJev()
        #expect(m.note == "No Jev key. Add it in Settings." && m.isIdle)
    }

    @Test func theCornerFollowsTheHandToEveryEdge() async throws {
        let h = try Home()
        let m = model(h), plot = Plot(size: CGSize(width: 800, height: 600), scale: .whole)
        m.pull(plot, to: CGPoint(x: -500, y: 5000))
        #expect(m.level.rest == 0 && m.level.least == smallest)
        #expect(plot.x(m.level.rest) == plot.frame.minX && plot.y(m.level.least) == plot.frame.maxY)
        m.pull(plot, to: CGPoint(x: 5000, y: -500), y: false)
        #expect(m.level.rest == 1096 && m.level.least == smallest)
        m.pull(plot, to: CGPoint(x: 0, y: -500), x: false)
        #expect(m.level.rest == 1096 && m.level.least == 240_000_000_000)
    }

    /// `AHTI_UV_SAMPLE=<a uv cache>` runs the real uv on a copy of it.
    @Test func theRealUvCleansOnePackage() async throws {
        guard let sample = ProcessInfo.processInfo.environment["AHTI_UV_SAMPLE"] else { return }
        let h = try Home()
        try h.file(".cache/x", 1)
        try FileManager.default.copyItem(atPath: sample, toPath: "\(h.places.home)/.cache/uv")
        let m = try await shown(h, [".cache/uv"])
        await m.enter(m.level.items[0])
        let before = m.level.items.map(\.name)
        let one = try #require(m.level.items.first { $0.name == "idna" })
        m.toggle(one)
        await m.sweep()
        #expect(m.asksTool && m.level.items.map(\.name) == before)
        await m.cleanByTool()
        #expect(m.note?.hasPrefix("Deleted: 1.") == true, "\(m.note ?? "")")
        #expect(Set(m.level.items.map(\.name)) == Set(before).subtracting(["idna"]) && before.count > 2)
        #expect(m.swept.isEmpty && m.level.marked.isEmpty)
    }

    /// Watches the main thread while the disk works: how long it was silent and what it could show.
    func watch(_ m: Model, _ work: () async -> Void) async -> (gap: Duration, seen: [Model.Work]) {
        var gap = Duration.zero, seen: [Model.Work] = []
        let ticker = Task {
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                gap = max(gap, ContinuousClock.now - last)
                last = .now
                if let w = m.work, w != seen.last { seen.append(w) }
            }
        }
        await work()
        ticker.cancel()
        return (gap, seen)
    }

    @Test func aSlowTrashIsShownStepByStepAndCanBeStopped() async throws {
        let h = try Home()
        let names = ["a", "b", "c", "d"].map { "Library/Caches/\($0)" }
        for n in names { try h.file("\(n)/x") }
        let trash = h.trash
        let slow = Remover(places: h.places) { url in
            Thread.sleep(forTimeInterval: 0.2)
            let to = URL(fileURLWithPath: "\(trash)/\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        let m = Model(places: h.places, remover: slow, key: { "" })
        m.level.items = try await shown(h, names).level.items
        m.level.least = 0; m.level.rest = 0; m.level.scale = Scale(low: 1000, high: 1e9)
        let (gap, seen) = await watch(m) {
            async let sweep: Void = m.sweep()
            while m.work?.done != 2 { try? await Task.sleep(for: .milliseconds(5)) }
            // What has left is gone from the map at once.
            #expect(m.level.items.count == 2 && m.isChanging)
            m.cancel()
            await sweep
        }
        #expect(gap < .milliseconds(150), "the main thread was silent for \(gap)")
        #expect(Set(seen.map(\.done)).isSuperset(of: [0, 1, 2]) && seen.last?.total == 4)
        // The thing on its way arrives, the next one stays.
        #expect(m.swept.first?.count == 3 && h.exists(names[3]) && m.isIdle && m.work == nil)
        await m.undo()
        #expect(names.allSatisfy(h.exists) && m.level.items.count == 4)
    }

    /// `AHTI_REAL_TRASH=1` moves made-up folders to the real Trash and takes them back.
    @Test func theRealTrashLeavesTheMainThreadFree() async throws {
        guard ProcessInfo.processInfo.environment["AHTI_REAL_TRASH"] != nil else { return }
        let h = try Home()
        let names = (1...4).map { "Library/Caches/ahti-probe-\($0)" }
        for n in names { for i in 0..<1500 { try h.file("\(n)/d\(i % 40)/f\(i)", 100) } }
        let m = Model(places: h.places, key: { "" })
        m.level.items = try await shown(h, names).level.items
        m.level.least = 0; m.level.rest = 0
        let began = ContinuousClock.now
        let (gap, _) = await watch(m) { await m.sweep() }
        print("REAL TRASH: \(ContinuousClock.now - began), silent \(gap), note \(m.note ?? "")")
        #expect(gap < .milliseconds(150) && m.swept.first?.count == 4)
        await m.undo()
        #expect(names.allSatisfy(h.exists) && m.swept.isEmpty)
    }
} }
