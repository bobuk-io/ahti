@testable import Ahti
@testable import AhtiCore
import BobukCore
import BobukUI
import Foundation
import Testing

private func thing(_ name: String, _ care: Care = .regen, bytes: UInt64 = 1_000_000_000, tied: Bool = true) -> Item {
    var it = Item(name: name, path: "/h/\(name)", care: care, bytes: bytes)
    it.tied = tied
    return it
}

/// A thing that is one clone of a group: `need` things hold the same `bytes` together.
private func clone(_ name: String, of id: UInt64, need: UInt32, bytes: UInt64 = 1_000_000_000) -> Item {
    var it = thing(name, bytes: bytes), ties = Ties()
    ties.add(disk: bytes, own: 0, cloneID: id, clones: need, ino: 0, links: 1)
    it.share(ties)
    return it
}

private func summary(_ marked: [Item], listed: Int? = nil, losses: [Item.ID: [String]] = [:], tool: Tool? = nil) -> RemovalSummary {
    RemovalSummary(marked: marked, listed: listed ?? marked.count, frees: Item.frees(marked), losses: losses, tool: tool)
}

@Suite struct RemovalSummaryTests {
    @Test func nothingMarkedSaysSoAndWarnsOfNothing() {
        for tool in [nil, Tool.uv] {
            let s = summary([], listed: 5, tool: tool)
            #expect(s.isEmpty && s.count == "Nothing marked" && s.warning == nil && s.alarm == .none && s.explanation.isEmpty)
        }
    }

    @Test func oneAndSeveralAreCountedAndSummedUp() {
        let one = summary([thing("a")], listed: 4)
        #expect(one.count == "Marked 1 of 4" && one.frees == 1_000_000_000 && one.explanation == "Comes free when you empty the Trash.")
        let two = summary([thing("a"), thing("b", bytes: 3_000_000_000)], listed: 4)
        #expect(two.count == "Marked 2 of 4" && two.frees == 4_000_000_000 && two.bytes == 4_000_000_000)
    }

    @Test func untilTheClonesAreKnownItIsOnlyTheMost() {
        #expect(summary([thing("a"), thing("b", tied: false)]).explanation == "At most. Comes free when you empty the Trash.")
        #expect(summary([thing("a", tied: false)], tool: .uv).explanation == "At most. Comes free at once.")
        #expect(summary([thing("a")], tool: .uv).explanation == "Comes free at once.")
        #expect(RemovalSummary(marked: [thing("a")], listed: 1, frees: nil).explanation == "Counting what comes free…")
    }

    @Test func aGroupOfClonesCountsOnceAndOnlyWhenItIsWhole() {
        let a = clone("a", of: 7, need: 3), b = clone("b", of: 7, need: 3), c = clone("c", of: 7, need: 3)
        let part = summary([a, b])
        #expect(part.frees == 0 && part.explanation == "Comes free when you empty the Trash. Looks like \(Amount.size(2_000_000_000)), but shares space with clones.")
        let whole = summary([a, b, c])
        #expect(whole.frees == 1_000_000_000 && whole.bytes == 3_000_000_000)
        #expect(Item.areApart([a, thing("x")]) && !Item.areApart([a, b]))
        // The words about the size start below nine tenths.
        func looks(_ frees: UInt64) -> Bool { RemovalSummary(marked: [thing("a", bytes: 1000)], listed: 1, frees: frees).explanation.contains("Looks like") }
        #expect(!looks(900) && looks(899))
    }

    @Test func everyKindOfThingHasItsOwnLine() {
        let regen = summary([thing("a")]), app = summary([thing("a", .app)]), own = summary([thing("a", .own)]), unknown = summary([thing("a", .unknown)])
        #expect(regen.risk == .regen && regen.alarm == .none && regen.warning == "All of it comes back by itself: it downloads or builds again.")
        #expect(app.risk == .app(1) && app.alarm == .none && app.warning == "1 app is marked. You can install it again.")
        #expect(own.risk == .own(1) && own.alarm == .warning && own.warning == "1 personal thing is marked. Nothing makes it again.")
        #expect(unknown.risk == .unknown(1) && unknown.alarm == .warning && unknown.warning == "1 unclear thing is marked. Look inside first.")
    }

    @Test func theStrongestRiskWins() {
        var all = [thing("r"), thing("a", .app), thing("u", .unknown), thing("o", .own), thing("o2", .own)]
        #expect(summary(all, losses: ["/h/o": ["not committed: 1 new"]]).warning == "Not everything is saved in git. “o”: not committed: 1 new.")
        #expect(summary(all, losses: ["/h/o": [], "/h/elsewhere": ["x"]]).risk == .own(2))
        all.removeLast(2)
        #expect(summary(all).risk == .unknown(1))
        all.removeLast()
        #expect(summary(all).risk == .app(1))
        // A cache of a removed app does not come back by itself.
        let left = RemovalSummary(marked: all, listed: 2, frees: 0, leftovers: ["/h/r", "/h/elsewhere"])
        #expect(left.risk == .leftover(1) && left.alarm == .warning)
        let five = (1...5).map { thing("p\($0)", .own) }
        let many = summary(five, losses: Dictionary(uniqueKeysWithValues: five.map { ($0.id, ["stashed: 1", "no remote"]) }))
        #expect(many.warning == "Not everything is saved in git: p1, p2, p3 and 2 more." && many.alarm == .warning)
    }

    @Test(arguments: Tool.allCases) func aToolAlwaysSaysThatThereIsNoWayBack(_ tool: Tool) throws {
        for care in Care.allCases {
            let s = summary([thing("a", care)], tool: tool), text = try #require(s.warning)
            #expect(text.hasPrefix("\(tool.name) does this, past the Trash. It cannot be undone. ") && s.alarm == .destructive)
            #expect(text.hasSuffix(try #require(s.risk).text) && !s.explanation.contains("empty the Trash"))
        }
        // The question says the same once more.
        #expect(tool.warning.hasPrefix("\(tool.name) does this, past the Trash. It cannot be undone"))
        guard tool == .docker else { return }
        let s = summary([thing("a")], tool: tool)
        #expect(s.warning?.hasSuffix("It is deleted for good, and the next builds take longer.") == true && s.explanation.hasPrefix("Docker's estimate."))
        #expect(tool.warning.hasSuffix("deleted for good, and the next builds take longer. Images, containers and volumes stay."))
    }

    @Test func theAlarmIsTheRoleOfTheKit() {
        #expect([RemovalSummary.Alarm.none, .warning, .destructive].map(\.role) == [.normal, .warning, .destructive])
    }
}


extension OnTheMainThread { @MainActor @Suite struct RemovalSummaryInTheModelTests {
    func model(_ h: Home, _ rels: [String]) throws -> Model {
        let m = Model(places: h.places, remover: h.remover, key: { "" })
        for r in rels { try h.file("\(r)/x") }
        m.level.items = try rels.map { var it = try h.item($0); it.bytes = 1_000_000; it.frees = 1_000_000; it.idle = 400; return it }
        m.level.least = 0; m.level.rest = 0
        return m
    }

    @Test func theNumbersFollowEveryMarkAtOnce() throws {
        let h = try Home(), m = try model(h, ["Library/Caches/a", "Library/Caches/b", "Library/Caches/c"])
        #expect(m.summary.count == "Marked 3 of 3" && m.summary.frees == 3_000_000 && m.canSweep)
        for _ in 0..<3 { for it in m.level.items { m.toggle(it); #expect(m.summary.frees == UInt64(m.level.marked.count) * 1_000_000) } }
        #expect(m.level.marked.isEmpty && m.summary.isEmpty && !m.canSweep && m.summary.warning == nil)
    }

    @Test func anOldCountIsNeverShownForNewMarks() async throws {
        let h = try Home(), m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = (0..<3).map { var it = clone("c\($0)", of: 7, need: 3); it.idle = 400; return it }
        m.level.least = 0; m.level.rest = 0
        for it in m.level.items { m.level.chosen[it.id] = true }
        #expect(m.summary.frees == nil && m.summary.explanation == "Counting what comes free…")
        await m.countFrees()
        #expect(m.summary.frees == 1_000_000_000)
        m.toggle(m.level.items[0])
        #expect(m.summary.frees == nil && m.summary.count == "Marked 2 of 3")
        // The marks change while it is counted: that answer is for other marks.
        async let late: Void = m.countFrees()
        await Task.yield()
        m.toggle(m.level.items[0])
        await late
        #expect(m.summary.frees == nil || m.summary.frees == 1_000_000_000)
        await m.countFrees()
        #expect(m.summary.frees == 1_000_000_000)
        // The facts about a thing are a part of the question too.
        m.level.items[0].tied = false
        #expect(m.summary.frees == nil && !m.summary.isExact)
        await m.countFrees()
        #expect(m.summary.explanation.hasPrefix("At most. "))
    }

    @Test func gitIsAskedBeforeTheMoveAndNoLeavesEverything() async throws {
        guard Repos.program != nil else { return }
        let r = try Repos()
        try r.make("p")
        let m = r.model
        var it = try r.home.item("p", care: .own)
        it.idle = 400
        m.level.items = [it]; m.level.least = 0; m.level.rest = 0
        #expect(!m.canSweep)
        m.toggle(it)
        #expect(m.summary.risk == .own(1) && m.canSweep)
        await m.sweep()
        #expect(m.warning != nil && r.home.exists("p/a.txt") && m.swept.isEmpty)
        #expect(m.summary.warning == "Not everything is saved in git. “p”: no remote, this is the only copy of the history.")
        // Cancel: nothing moves and the mark stays.
        m.warning = nil
        #expect(r.home.exists("p/a.txt") && m.summary.count == "Marked 1 of 1" && m.canSweep)
        await m.sweep(sure: true)
        #expect(!r.home.exists("p") && m.summary.isEmpty && !m.canSweep)
        await m.undo()
        #expect(r.home.exists("p/a.txt") && m.swept.isEmpty)

        // A build nobody has looked into is not marked by the app, and a person's mark says so.
        try r.home.file("p/target/x", 10)
        var build = try r.home.item("p/target")
        build.idle = 400; build.build = true
        m.level.items = [build]
        #expect(build.safe && !m.canSweep)
        m.toggle(build)
        #expect(m.summary.risk == .unchecked(1) && m.summary.alarm == .none && m.canSweep)
        // What has come into it since the scan is found before the move.
        try r.home.file("p/target/deploy/a-keypair.json", 1)
        await m.sweep()
        #expect(m.warning == .init(lines: ["“p/target”: keys that no build makes again: a-keypair.json"], ids: [build.id], builds: true) && m.swept.isEmpty)
        #expect(m.summary.warning == "Not everything marked can be made again. “p/target”: keys that no build makes again: a-keypair.json.")
        m.warning = nil
        #expect(r.home.exists("p/target/x") && r.home.exists("p/target/deploy/a-keypair.json") && m.summary.count == "Marked 1 of 1" && m.canSweep)
        try FileManager.default.removeItem(atPath: r.path("p/target/deploy"))
        await m.sweep()
        #expect(m.warning == nil && !r.home.exists("p/target") && r.home.exists("p/a.txt"))
    }

    @Test func aToolAsksFirstAndLeavesNothingToPutBack() async throws {
        let h = try Home()
        try h.file(".local/share/uv/tools/ruff/uv-receipt.toml", 100); try h.file(".local/share/uv/tools/ruff/bin", 500_000)
        // A fake uv that really removes.
        _ = try h.dir.executable("home/.local/bin/uv", script: "#!/bin/sh\nrm -rf '\(h.places.home)/.local/share/uv/tools/ruff'\n")
        let m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = [try h.item(".local/share/uv/tools")]
        await m.enter(m.level.items[0])
        #expect(m.level.tool == .uvTools && m.removal.role == .destructive && !m.canSweep && m.summary.warning == nil)
        m.toggle(try #require(m.level.items.first))
        #expect(m.canSweep && m.summary.warning?.hasPrefix("uv does this, past the Trash. It cannot be undone.") == true)
        await m.sweep()
        #expect(m.asksTool && h.exists(".local/share/uv/tools/ruff/bin") && m.isIdle)
        m.asksTool = false
        #expect(m.summary.count == "Marked 1 of 1")
        await m.cleanByTool()
        #expect(!h.exists(".local/share/uv/tools/ruff") && m.swept.isEmpty && m.summary.isEmpty)
        await m.undo()
        #expect(!h.exists(".local/share/uv/tools/ruff"))

        // The build cache of a made-up Docker: 12.5 GB, of which half a gigabyte turns out to be in use.
        let d = try FakeDocker(try Home())
        try d.socket(); try d.says("12.5GB")
        d.env = ["DOCKER_HOST": "unix://\(d.home.places.home)/\(FakeDocker.own)"]
        let c = Model(places: d.places, remover: Remover(places: d.places), key: { "" })
        await c.scan(); await c.learned()
        await c.enter(try #require(c.level.items.first))
        #expect(c.level.tool == .docker && c.removal.role == .destructive && !c.canSweep)
        c.toggle(try #require(c.level.items.first))
        #expect(c.canSweep && c.summary.risk == .slower && c.summary.frees == 12_500_000_000)
        await c.sweep()
        #expect(c.asksTool && c.isIdle)
        // No: nothing but measuring has happened, and the mark stays.
        c.asksTool = false
        #expect(d.log == [FakeDocker.df, FakeDocker.df] && c.summary.count == "Marked 1 of 1" && c.level.items.map(\.bytes) == [12_500_000_000])
        // Docker refuses: its own words, and the estimate is as it was.
        await c.cleanByTool()
        #expect(c.note == "docker: Error response from daemon: busy." && c.level.items.map(\.bytes) == [12_500_000_000] && !c.canSweep)
        func yes() async throws { c.toggle(try #require(c.level.items.first)); await c.sweep(); c.asksTool = false; await c.cleanByTool() }
        try d.says("500MB", "after")
        try await yes()
        #expect(c.note == "Build cache deleted: about 12 GB came free on Docker's disk. Left: 500 MB." && c.level.items.map(\.bytes) == [500_000_000] && c.levels[0].items.map(\.bytes) == [500_000_000])
        try d.says("0B", "after")
        try await yes()
        #expect(c.note == "Build cache deleted: about 500 MB came free on Docker's disk." && c.level.items.isEmpty && c.levels[0].items.isEmpty && c.swept.isEmpty && !c.canSweep)
        let df = FakeDocker.df, prune = FakeDocker.prune, all: [String] = [df, df, prune, df, prune, df, prune, df]
        #expect(d.log == all)
    }

    @Test func aStoppedMoveCountsWhatIsLeftAndComesBack() async throws {
        let h = try Home(), names = ["Library/Caches/a", "Library/Caches/b", "Library/Caches/c"], trash = h.trash
        let ready = try model(h, names)
        let m = Model(places: h.places, remover: Remover(places: h.places) { url in
            Thread.sleep(forTimeInterval: 0.1)
            let to = URL(fileURLWithPath: "\(trash)/\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }, key: { "" })
        m.level = ready.level
        m.level.scale = Scale(low: 1000, high: 1e9)
        #expect(m.removal.role == .normal)
        async let sweep: Void = m.sweep()
        while m.work?.done != 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(m.isChanging && !m.canSweep && m.work?.bytes == 1_000_000)
        m.cancel()
        #expect(m.work?.stopping == true)
        await sweep
        #expect(m.summary.count == "Marked 1 of 1" && m.summary.frees == 1_000_000 && m.canSweep && m.swept.count == 1)
        await m.undo()
        #expect(names.allSatisfy(h.exists) && m.summary.count == "Marked 3 of 3" && m.swept.isEmpty)
    }

    @Test func aFolderOnlyToLookAtHasNothingToRemove() async throws {
        let h = try Home()
        try h.file(".ollama/models/blobs/x", 500_000)
        let m = try model(h, [])
        m.level.items = [try h.item(".ollama")]
        await m.enter(m.level.items[0])
        #expect(m.level.sealed != nil && m.summary.isEmpty && m.summary.warning == nil && !m.canSweep)
    }
} }
