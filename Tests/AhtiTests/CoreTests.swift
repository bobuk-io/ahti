import BobukCore
@testable import AhtiCore
import BobukTestSupport
import Foundation
import Testing

let day = 86_400

/// A made-up home folder. `real` because /var is a link on macOS.
final class Home {
    let dir: TemporaryDirectory
    let places: Places
    init() throws {
        dir = try TemporaryDirectory(prefix: "ahti-test")
        let root = dir.url.resolvingSymlinksInPath().path.replacingOccurrences(of: "/var/", with: "/private/var/").replacingOccurrences(of: "/private/private", with: "/private")
        places = Places(home: root + "/home", apps: root + "/apps")
        for p in [places.home, places.apps, root + "/trash"] { try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true) }
    }
    deinit { dir.remove() }
    var trash: String { (places.home as NSString).deletingLastPathComponent + "/trash" }

    @discardableResult func file(_ rel: String, _ bytes: Int = 100_000, age: Int = 0) throws -> String {
        let path = "\(places.home)/\(rel)"
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-Double(age * day))], ofItemAtPath: path)
        return path
    }

    /// The thing as the scan would have found it.
    func item(_ rel: String, care: Care = .regen) throws -> Item {
        var st = stat()
        let path = "\(places.home)/\(rel)"
        try #require(lstat(path, &st) == 0)
        var it = Item(name: rel, path: path, care: care, bytes: 1)
        it.dev = st.st_dev; it.ino = st.st_ino; it.folder = st.st_mode & S_IFMT == S_IFDIR; it.opens = it.folder || Shelf.isVideoLibrary(rel)
        return it
    }

    var remover: Remover {
        let trash = trash
        return Remover(places: places) { url in
            let to = URL(fileURLWithPath: "\(trash)/\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
    }
    /// The note that macOS keeps in a container.
    func note(_ folder: String, _ id: Any) throws {
        try file("\(folder)/\(Owner.note)", 1)
        try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": id, "MCMMetadataContentClass": 2], format: .binary, options: 0)
            .write(to: URL(fileURLWithPath: "\(places.home)/\(folder)/\(Owner.note)"))
    }
    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: "\(places.home)/\(rel)") }
}

@Suite struct RuleTests {
    @Test(arguments: ["Library/Mail", "Library/Messages/x", "Library/Mobile Documents", "Library/Keychains", ".ssh", ".gnupg/x", ".config/a", ".Trash/a",
                      "Library/Containers/com.apple.mail", "Library/Application Support/AddressBook/x", "Public"])
    func privatePlacesAreNeverShownOrMoved(_ rel: String) {
        #expect(Rules.home(rel, dir: true).how == .hide || Rules.home(rel.split(separator: "/").prefix(2).joined(separator: "/"), dir: true).how == .hide)
        #expect(!Rules.mayRemove(rel))
    }

    @Test(arguments: ["Documents", "Library", "Library/Caches", "Library/Application Support", ".cache", ".local/share", "", "a/../b", "/etc", "a//b", "Pictures/All.photoslibrary/originals"])
    func containersAndOddPathsAreNotMoved(_ rel: String) { #expect(!Rules.mayRemove(rel)) }

    @Test(arguments: ["Documents/big", "Library/Caches/a", "Library/Caches/a/b/c", ".cache/uv", "Library/Application Support/Foo/bar", "work/site/node_modules", ".local/share/uv/python/cpython-3.12"])
    func thingsAndTheirPartsMayBeMoved(_ rel: String) { #expect(Rules.mayRemove(rel)) }

    @Test func aTargetIsABuildOnlyBesideCargo() {
        #expect(Rules.home("p/target", dir: true, beside: .cargo).care == .regen)
        #expect(Rules.home("p/target", dir: true).care == .own)
    }

    @Test func connectedPartsAreSealed() {
        for rel in [".ollama/models", ".npm/_cacache", "Library/Developer/CoreSimulator/Devices", "Library/Application Support/MobileSync/Backup/1", "p/.git/objects", ".cache/huggingface/hub/models--a--b"] { #expect(Rules.sealed(rel) != nil) }
        for rel in [".npm", ".cache/huggingface/hub", "Library/Application Support/MobileSync/Backup", "p"] { #expect(Rules.sealed(rel) == nil) }
    }

    @Test func onlyTheNoteOfMacOSNamesAnOwner() throws {
        let h = try Home(), uuid = "5E0C6A53-6B0B-4B5E-9E0B-0B7A3E1C2D4F"
        func owner(_ folder: String) -> Owner { Owner.read("\(h.places.home)/Library/\(folder)/Data/Library/Caches", h.places) }
        // The same identifier, or an app from the iPhone.
        for (folder, id) in [("com.acme.app", "com.acme.app"), (uuid, "com.acme.phone")] {
            try h.note("Library/Containers/\(folder)", id)
            #expect(owner("Containers/\(folder)") == .app(id))
        }
        // Another app, no identifier, a part of the system, a group, a team, a part of an app.
        for (folder, id) in [("com.acme.a", "com.acme.b"), ("com.acme.c", 7), ("word", "word"), (uuid, "com.apple.thing"), (uuid, "group.com.acme"), (uuid, "ABCDE12345.com.acme"),
                             ("com.acme.LoginHelper", "com.acme.LoginHelper")] as [(String, Any)] {
            try h.note("Library/Containers/\(folder)", id)
            #expect(owner("Containers/\(folder)") == .unclear, "\(folder) \(id)")
        }
        // Shared by several apps, whatever the note says.
        try h.note("Library/Group Containers/com.acme.app", "com.acme.app")
        #expect(owner("Group Containers/com.acme.app") == .unclear)
        // Only a name, a broken note, a link and a note that is closed.
        try h.file("Library/Containers/com.acme.bare/x"); try h.file("Library/Containers/com.acme.broken/\(Owner.note)", 100)
        try h.file("Library/Containers/com.acme.app2/x"); try h.note("Library/Containers/com.acme.closed", "com.acme.closed")
        let real = "\(h.places.home)/Library/Containers/com.acme.app/\(Owner.note)", closed = "\(h.places.home)/Library/Containers/com.acme.closed/\(Owner.note)"
        try FileManager.default.createSymbolicLink(atPath: real.replacing("acme.app", with: "acme.app2"), withDestinationPath: real)
        chmod(closed, 0)
        for n in ["bare", "broken", "app2", "closed"] { #expect(owner("Containers/com.acme.\(n)") == .unclear, "\(n)") }
        #expect(Owner.read("\(h.places.home)/Library/Caches/com.acme.app", h.places) == .unclear)
    }

    @Test func anAppIsRemovedOnlyWhenEveryAnswerIsNo() {
        let app = Owner.app("com.acme.app.share")
        func ask(_ o: Owner = app, named: String? = nil, installed: [String: Bool?] = [:], runs: String? = nil) -> Owner {
            o.checked(named: { $0 == named }, installed: { installed[$0] ?? false }, runs: { ids in runs.map(ids.contains) ?? false })
        }
        #expect(ask() == .removed("com.acme.app.share") && ask(.unclear) == .unclear)
        // The app that it is a part of counts as well.
        #expect(ask(named: "com.acme.app") == app && ask(installed: ["com.acme.app": true]) == app && ask(runs: "com.acme.app") == app)
        #expect(ask(installed: ["com.acme.app": Bool?.none]) == app)
    }
}

@Suite struct WalkTests {
    @Test func theWalkAgreesWithDu() throws {
        let h = try Home()
        for i in 0..<300 { try h.file("a/d\(i % 7)/e\(i % 3)/f\(i)/имя \(i).bin", 1000 + i * 900) }
        try h.file("a/one", 500_000)
        try FileManager.default.linkItem(atPath: "\(h.places.home)/a/one", toPath: "\(h.places.home)/a/two")
        try FileManager.default.createSymbolicLink(atPath: "\(h.places.home)/a/loop", withDestinationPath: h.places.home)
        let progress = Tally()
        let big = try #require(Walker(progress: progress, keep: .children).survey(h.places.home))
        let du = Process(), pipe = Pipe()
        du.executableURL = URL(fileURLWithPath: "/usr/bin/du"); du.arguments = ["-sk", h.places.home]; du.standardOutput = pipe
        try du.run(); du.waitUntilExit()
        let kb = try #require(UInt64(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).prefix { $0.isNumber }))
        #expect(big.bytes == kb * 1024)
        #expect(progress.count.files == 303)
        #expect(big.kids.map(\.name) == ["a"])
    }

    @Test func aClosedFolderIsCountedAndAStopEndsTheWalk() throws {
        let h = try Home()
        try h.file("a/b/c")
        chmod("\(h.places.home)/a/b", 0)
        defer { chmod("\(h.places.home)/a/b", 0o755) }
        let p = Tally()
        _ = Walker(progress: p, keep: .children).survey(h.places.home)
        #expect(p.count.closed == 1 && p.gaps == [Gap(path: "\(h.places.home)/a/b", why: .closed)])
        // What is too small to be kept is noted beside what is, a link is not, and what the rules keep out of has its own reason.
        try h.file("big", 900_000); try h.file("a/d/x", 5000); try h.file("private/y")
        try FileManager.default.createSymbolicLink(atPath: "\(h.places.home)/link", withDestinationPath: h.places.home)
        let q = Tally(), home = try #require(Walker(progress: q, keep: .big(500_000), ties: false, notes: true).survey(h.places.home, skip: { $0 == "private" }))
        #expect(home.kids.map(\.name) == ["big"] && home.small.map(\.name) == ["a"] && home.small[0].bytes >= 5000 && !home.crowded)
        #expect(q.gaps == [Gap(path: "\(h.places.home)/a/b", why: .closed), Gap(path: "\(h.places.home)/private", why: .hidden)] && q.count.closed == 1)
        let stopped = Tally(); stopped.stop()
        #expect(Walker(progress: stopped, keep: .children).survey(h.places.home) == nil)
    }
}

@Suite struct ScanHistoryTests {
    typealias Spot = Snapshot.Spot
    static let mb: UInt64 = 1_000_000
    func thing(_ name: String, _ mb: UInt64, elsewhere: UInt64? = nil) -> Spot { Spot(name: name, bytes: mb * Self.mb, thing: true, elsewhere: elsewhere.map { $0 * Self.mb }) }
    func small(_ name: String, _ mb: UInt64) -> Spot { Spot(name: name, bytes: mb * Self.mb) }
    func folder(_ name: String, _ kids: [Spot], crowded: Bool? = nil) -> Spot { Spot(name: name, bytes: kids.reduce(0) { $0 + $1.bytes }, kids: kids, crowded: crowded) }
    func shot(_ at: Int, _ kids: [Spot], gaps: [(String, Gap.Why)] = [], least: UInt64 = smallest, apps: Bool = true) -> Snapshot {
        Snapshot(at: at, least: least, roots: [.init(path: "/h", spot: folder("h", kids))] + (apps ? [.init(path: "/apps", spot: folder("apps", []))] : []), gaps: gaps.map { Gap(path: "/h/" + $0.0, why: $0.1) })
    }
    func change(_ a: Snapshot, _ b: Snapshot, _ path: String) -> Growth.Change? { let g = Growth(from: a, to: b); return (g.changes + g.unclear).first { $0.path == "/h/" + path } }

    @Test func theLargestIncreaseComesFirstAndNothingCountsTwice() {
        let a = shot(1, [thing("grew", 300), thing("shrank", 900), thing("gone", 400), thing("same", 500), small("rises", 150), thing("falls", 250), thing("work", 1000)])
        // `work` is in use now, so the map shows its parts; the whole of it stands for them.
        let b = shot(2, [thing("grew", 800), thing("shrank", 600), thing("new", 700), Spot(name: "same", bytes: 500 * Self.mb + 4096, thing: true), thing("rises", 260), small("falls", 190),
                         folder("work", [thing("old", 900), thing("fresh", 300)])])
        let g = Growth(from: a, to: b)
        #expect(g.changes.map(\.path) == ["new", "grew", "work", "rises", "falls", "shrank", "gone"].map { "/h/" + $0 })
        #expect(g.changes.map { ($0.delta ?? 0) / 1_000_000 } == [700, 500, 200, 110, -60, -300, -400])
        #expect(g.changes.map(\.kind) == [.appeared, .grew, .grew, .grew, .shrank, .shrank, .gone] && g.changes.filter(\.crossed).map(\.path) == ["/h/rises", "/h/falls"])
        #expect(g.changes[0].before == .none && g.changes[6].after == .none && g.same == 1 && g.unclear.isEmpty && !g.scopeDiffers)
        #expect(g.sum(up: true).bytes == 1510 * Self.mb && g.sum(up: false).bytes == 760 * Self.mb && !g.sum(up: true).isAtLeast)
    }

    @Test func onlyWhatBothScansSawIsCompared() {
        let x = shot(1, [thing("x", 300)]), none = shot(2, [])
        // Not read, or not looked at, is neither new nor gone, and never a zero.
        #expect(change(shot(1, [], gaps: [("x", .closed)]), x, "x") == .init(path: "/h/x", before: .unread, after: .exact(300 * Self.mb), kind: .unclear(.access)))
        #expect(change(x, shot(2, [], gaps: [("x", .hidden)]), "x")?.kind == .unclear(.scope) && change(x, shot(2, [], gaps: [("x", .failed)]), "x")?.after == .unread)
        #expect(change(x, none, "x")?.kind == .gone)
        // A part that was closed in one of them explains any difference; closed in both, the rest can be compared.
        let shut: [(String, Gap.Why)] = [("x/in", .closed)], grown = [thing("x", 900)]
        #expect(change(x, shot(2, grown, gaps: shut), "x")?.kind == .unclear(.access))
        let both = change(shot(1, [thing("x", 300)], gaps: shut), shot(2, grown, gaps: shut), "x")
        #expect(both?.kind == .grew && both?.partly == true)
        // The folder was too small to be written down, or there was too much in it: only a limit is known.
        let deep = shot(2, [folder("p", [thing("x", 300)])])
        let rose = change(shot(1, [small("p", 50)]), deep, "p/x"), fell = change(deep, shot(3, [folder("p", [small("y", 201)], crowded: true)]), "p/x")
        #expect(rose?.kind == .rose && rose?.before == .below(50 * Self.mb) && rose?.delta == 250_000_000)
        #expect(fell?.kind == .fell && fell?.after == .below(smallest) && fell?.delta == -100_000_000)
        #expect(change(shot(1, [small("p", 400)]), deep, "p/x")?.kind == .unclear(.detail))
        // The limit leaves out what was not read as well, so a part that only one scan saw makes no growth and no loss of it.
        for (why, doubt) in [(Gap.Why.closed, Growth.Doubt.access), (.failed, .access), (.hidden, .scope), (.elsewhere, .scope)] {
            let low = shot(1, [small("p", 50)], gaps: [("p/x/in", why)]), up = Growth(from: low, to: deep), down = Growth(from: deep, to: low)
            #expect(up.unclear.map(\.kind) == [.unclear(doubt)] && down.unclear.map(\.kind) == [.unclear(doubt)])
            #expect(up.changes.isEmpty && down.changes.isEmpty && up.sum(up: true).bytes == 0 && down.sum(up: false).bytes == 0)
        }
        // Closed in both, or closed beside it, it explains nothing.
        let alike = change(shot(1, [small("p", 50)], gaps: [("p/x/in", .closed)]), shot(2, [folder("p", [thing("x", 300)])], gaps: [("p/x/in", .closed)]), "p/x")
        #expect(alike?.kind == .rose && alike?.partly == true && change(shot(1, [small("p", 50)], gaps: [("p/y", .closed)]), deep, "p/x")?.kind == .rose)
        // Hard links count where they are met first.
        #expect(change(x, shot(2, [thing("x", 500, elsewhere: 250)]), "x")?.kind == .unclear(.names) && change(x, shot(2, [thing("x", 900, elsewhere: 250)]), "x")?.kind == .grew)
        // Another scope is said, and what lies outside of it is not judged.
        let app = Snapshot(at: 3, roots: [.init(path: "/h", spot: folder("h", [])), .init(path: "/apps", spot: folder("apps", [thing("A.app", 700)]))])
        let g = Growth(from: shot(1, [], apps: false), to: app)
        #expect(g.scopeDiffers && g.changes.isEmpty && g.unclear.map(\.kind) == [.unclear(.scope)])
        let c = Growth(from: shot(1, [small("c", 1), small("d", 1)], gaps: [("a", .closed), ("b", .closed), ("deleted", .closed)]), to: shot(2, [small("a", 1)], gaps: [("b", .closed), ("c", .failed), ("d", .closed)]))
        #expect(c.opened == 1 && c.closed == 2 && c.stayedClosed == 1 && !c.scopeDiffers)
    }

    /// A build leaves its project, and the project is too small to be written down after that.
    @Test func aScanBecomesEvidence() throws {
        let h = try Home(), at = h.places.home
        func snap() throws -> Snapshot {
            let p = Tally(), home = try #require(Walker(progress: p, keep: .big(500_000), ties: false, notes: true).survey(at))
            var picking = Picking(root: at, now: Int(Date.now.timeIntervalSince1970)); picking.pick(home)
            return try #require(Snapshot(Scan(items: picking.out, date: .now, home: home, apps: nil, gaps: p.gaps), h.places))
        }
        try h.file("p/Cargo.toml", 10); try h.file("p/src/a", 1000); try h.file("p/target/x", 900_000, age: 90); try h.file("p/node_modules/x", 800_000, age: 90); try h.file("Library/Caches/tiny", 100)
        let a = try snap(), build = "\(at)/p/target", packages = "\(at)/p/node_modules"
        #expect(a.things == [build, packages] && Seen(a).size(of: "\(at)/p/src") != .none && Seen(a).size(of: "\(at)/p/other") == .none)
        try FileManager.default.removeItem(atPath: build)
        try FileManager.default.removeItem(atPath: packages); try h.file("p/node_modules/x", 100_000)
        var b = try snap()
        guard case .below = Seen(b).size(of: build), case .below = Seen(b).size(of: packages) else { Issue.record("nothing was asked about these yet"); return }
        b.look(for: a.things)
        #expect(b.gone == [build] && Seen(b).size(of: build) == .none)
        // No applications folder at all: nothing is in it.
        #expect(Seen(b).size(of: "\(h.places.apps)/A.app") == .none)
        #expect(Snapshot(Scan(items: [], date: .now, home: nil, apps: nil, gaps: []), h.places) == nil)
    }

    @Test func theHistoryStaysWithinBothLimits() throws {
        let h = try Home(), folder = h.places.history
        func saved(_ o: ScanHistory.Outcome) throws -> ScanHistory.Saved { if case .saved(let s) = o { return s }; throw CocoaError(.fileWriteUnknown) }
        let store = ScanHistory(folder: folder, most: 3), first = shot(1_700_000_000_000, [thing("a", 300), small("b", 1)], gaps: [("c", .closed)])
        #expect(ScanHistory(folder: folder).most == 20 && ScanHistory(folder: folder).room == 50_000_000 && store.list().isEmpty)
        let one = try saved(store.save(first))
        // Another start of the app reads the same.
        let again = ScanHistory(folder: folder, most: 3)
        #expect(again.list() == [one] && one.date == first.date)
        #expect(try again.load(one.id) == first)
        for n in 1...3 { _ = try saved(store.save(shot(1_700_000_000_000 + n, [thing("a", 300)]))) }
        #expect(store.list().map { Int(($0.date.timeIntervalSince1970 * 1000).rounded()) - 1_700_000_000_000 } == [3, 2, 1])
        // Too much altogether: the oldest go. Too much for one: it is refused, and nothing goes for it.
        let big = shot(1_700_000_000_009, (0..<40).map { thing("thing number \($0)", 300) }), size = try JSONEncoder().encode(big).count
        let tight = ScanHistory(folder: folder, most: 20, room: UInt64(size) + store.list()[0].bytes + 20)
        #expect(try saved(tight.save(big)) == tight.list()[0] && tight.list().count == 2)
        let before = tight.list()
        guard case .tooBig(let n) = ScanHistory(folder: folder, room: 500).save(big) else { Issue.record("an oversized record was kept"); return }
        #expect(n > 500 && tight.list() == before)
    }

    @Test func onlyScansAreReadAndDeleted() throws {
        let h = try Home(), store = ScanHistory(folder: h.places.history), rel = "Library/Application Support/Ahti/history", kept = try h.file("Library/Caches/a/x", 1000)
        for n in 0..<3 { guard case .saved = store.save(shot(1_700_000_000_000 + n, [Spot(name: "Library", bytes: 1, kids: [thing("Caches", 300)])])) else { Issue.record("not saved"); return } }
        try h.file("\(rel)/notes.txt", 5); let alien = "scan-1700000000009-0123abcd.json"
        try FileManager.default.createSymbolicLink(atPath: "\(h.places.home)/\(rel)/\(alien)", withDestinationPath: kept)
        let list = store.list()
        #expect(list.count == 3 && !store.remove("../agent") && !store.remove("notes.txt") && !store.remove(alien))
        // Cut off: it is not taken for a shorter scan, but it can be deleted.
        let cut = "\(h.places.home)/\(rel)/\(list[0].id)"
        try Data(contentsOf: URL(fileURLWithPath: cut)).dropLast(20).write(to: URL(fileURLWithPath: cut))
        #expect(throws: (any Error).self) { try store.load(list[0].id) }
        #expect(store.remove(list[0].id) && store.list() == Array(list.dropFirst()))
        #expect(store.removeAll() && store.list().isEmpty && h.exists("\(rel)/notes.txt") && h.exists("Library/Caches/a/x"))
    }
}

@Suite struct FindsTests {
    @Test func theWalkRemembersWhatNoBuildMakes() throws {
        let h = try Home(), at = "\(h.places.home)/p/target"
        try h.file("p/Cargo.toml", 1); try h.file("p/target/debug/deps/a/b/c/x")
        try h.file("p/target/deploy/App-Keypair.json", 1); try h.file("p/target/deploy/keypair.json", 1)
        try h.file("p/target/tool/.git/HEAD", 1); try h.file("p/target/tool/.git/objects/a", 1); try h.file("p/target/tool/.git/refs/a", 1)
        try h.file("p/target/bare/HEAD", 1); try h.file("p/target/bare/objects/a", 1); try h.file("p/target/bare/refs/a", 1)
        func target() throws -> Item {
            let home = try #require(Walker(progress: Tally(), keep: .depth(2), ties: false).survey(h.places.home))
            var p = Picking(root: h.places.home, now: 0)
            p.pick(home)
            return try #require(p.out.first { $0.path == at })
        }
        let it = try target()
        #expect(it.build && Finds.read(it).repos.sorted() == it.finds.repos.sorted() && Finds.read(it).keys == it.finds.keys)
        #expect(it.finds.keys == ["\(at)/deploy/App-Keypair.json"] && it.finds.repos.sorted() == ["\(at)/bare", "\(at)/tool"] && !it.finds.unread)
        // A folder that stays closed may hold anything, however deep it lies.
        chmod("\(at)/debug/deps/a/b/c", 0)
        defer { chmod("\(at)/debug/deps/a/b/c", 0o755) }
        #expect(try target().finds.unread)
        // Its parts carry the same doubts.
        let parts = try #require(look(inside: it, h.places, progress: Tally())).items
        #expect(parts.allSatisfy(\.build) && parts.first { $0.name == "deploy" }?.finds.keys.count == 1)
    }

    @Test func onlyWhatStandsInAProjectIsABuild() {
        for r in [Rules.home("p/target", dir: true, beside: .cargo), Rules.home("p/node_modules", dir: true), Rules.home("p/x", dir: true, inside: .venv), Rules.home("Library/Developer/Xcode/DerivedData/a", dir: true)] { #expect(r.build && r.care == .regen) }
        for p in ["Library/Caches/a", ".cargo/registry", "p/target", "Library/Developer/Xcode/DerivedData"] { #expect(!Rules.home(p, dir: true).build) }
    }
}

@Suite struct PickTests {
    func big(_ name: String, _ gb: Double, age: Int = 400, _ kids: [Big] = [], dir: Bool = true, marks: Marks = []) -> Big {
        let b = Big(name)
        b.bytes = UInt64(gb * 1e9); b.newest = 1_800_000_000 - age * day; b.dir = dir; b.kids = kids; b.marks = marks
        return b
    }
    func names(_ root: Big) -> [String] {
        var p = Picking(root: "/h", now: 1_800_000_000)
        p.pick(root)
        for a in p.out { for b in p.out where a.path != b.path { #expect(!b.path.hasPrefix(a.path + "/")) } }
        return p.out.map(\.path)
    }

    @Test func thingsNeverOverlap() {
        let site = big("site", 5, [big("node_modules", 3)])
        #expect(names(big("h", 9, [site])) == ["/h/site/node_modules"])
        #expect(names(big("h", 9, [big("site", 9, [big("node_modules", 3)])])) == ["/h/site"])
        #expect(names(big("h", 9, [big("work", 9, age: 1, [big("old", 4), big("new", 5, age: 1)])])) == ["/h/work/old", "/h/work/new"])
        #expect(names(big("h", 9, [big("repo", 9, age: 1, [big("old", 4)], marks: .git)])) == ["/h/repo"])
    }

    @Test func onlyKnownAndOldThingsAreMarked() {
        var it = Item(name: "a", path: "/h/a", care: .regen, bytes: 1)
        it.idle = 6; #expect(!it.safe)
        it.idle = 7; #expect(it.safe)
        it.quiet = true; #expect(!it.safe)
        it.quiet = false; it.jev = true; #expect(!it.safe)
        var app = Item(name: "a", path: "/h/a", care: .app, bytes: 1)
        app.date(used: nil, added: 0, now: 400 * day); #expect(app.by == .never && app.idle == 400 && !app.safe)
        app.date(used: 100 * day, added: 0, now: 400 * day); #expect(app.idle == 300 && app.safe)
    }
}

@Suite struct InsideTests {
    @Test func aFolderShowsItsPartsAndThePartsAddUp() throws {
        let h = try Home()
        try h.file("Library/Caches/tool/old/a", 900_000, age: 300)
        try h.file("Library/Caches/tool/new/b", 400_000)
        try h.file("Library/Caches/tool/file.bin", 300_000, age: 50)
        try h.file("Library/Caches/tool/tiny", 1)
        let got = try #require(look(inside: h.item("Library/Caches/tool"), h.places, progress: Tally()))
        #expect(got.items.map(\.name) == ["old", "new", "file.bin", "tiny"])
        #expect(got.items.allSatisfy { $0.care == .regen })
        #expect(got.items[0].idle == 300 && got.items[0].folder && !got.items[2].folder)
        #expect(got.items.reduce(0) { $0 + $1.bytes } + got.restBytes == got.bytes)
        #expect(got.sealed == nil && got.tool == nil)
        // One level deeper, from what the first one gave.
        let deeper = try #require(look(inside: got.items[0], h.places, progress: Tally()))
        #expect(deeper.items.map(\.name) == ["a"])
        #expect(look(inside: got.items[2], h.places, progress: Tally()) == nil)
    }

    @Test func partsKeepTheirOwnMeaning() throws {
        let h = try Home()
        try h.file("work/site/node_modules/x", 500_000)
        try h.file("work/site/package.json", 10)
        try h.file("work/site/.git/objects/x", 400_000)
        try h.file(".foo/Data/x", 400_000)
        let site = try #require(look(inside: h.item("work/site", care: .own), h.places, progress: Tally()))
        #expect(site.items.first { $0.name == "node_modules" }?.care == .regen)
        #expect(site.items.first { $0.name == ".git" }?.what == "git history")
        let foo = try #require(look(inside: h.item(".foo", care: .unknown), h.places, progress: Tally()))
        #expect(foo.items.map(\.care) == [.unknown])
    }

    @Test func aHiddenPartIsCountedButNotShown() throws {
        let h = try Home()
        try h.file(".local/share/keyrings/x", 500_000)
        try h.file(".local/share/other/x", 500_000)
        let got = try #require(look(inside: h.item(".local/share", care: .unknown), h.places, progress: Tally()))
        #expect(got.items.map(\.name) == ["other"])
        #expect(got.restBytes >= 500_000)
    }

    func uv(_ h: Home) throws {
        try h.file(".cache/uv/CACHEDIR.TAG", 43)
        try h.file(".cache/uv/archive-v0/Ab1/torch/lib.so", 900_000, age: 200)
        try h.file(".cache/uv/archive-v0/Ab1/torch-2.9.0.dist-info/METADATA", 10, age: 200)
        try h.file(".cache/uv/archive-v0/Ab2/torch/lib.so", 700_000, age: 100)
        try h.file(".cache/uv/archive-v0/Ab2/torch-2.10.0.dist-info/METADATA", 10, age: 100)
        try h.file(".cache/uv/archive-v0/Cd/charset_normalizer-3.5.3.dist-info/METADATA", 300_000, age: 9)
        try h.file(".cache/uv/archive-v0/Env/a-1.dist-info/x", 200_000)
        try h.file(".cache/uv/archive-v0/Env/b-1.dist-info/x", 200_000)
        try h.file(".cache/uv/wheels-v8/pypi/torch/2.9.0.http", 50_000, age: 200)
    }

    @Test func theUvCacheIsShownByPackage() throws {
        let h = try Home()
        try uv(h)
        let got = try #require(look(inside: h.item(".cache/uv"), h.places, progress: Tally()))
        #expect(got.tool == .uv)
        #expect(got.items.map(\.name) == ["torch", "charset-normalizer"])
        #expect(got.items[0].bytes > 1_600_000 && got.items[0].idle == 100)
        #expect(got.restBytes >= 400_000)
        #expect(got.items.allSatisfy { !$0.safe && !$0.folder && Remover(places: h.places).refuse($0) != nil })
    }

    @Test func onlyUvCleansItsCache() async throws {
        let h = try Home()
        try uv(h)
        let log = "\(h.trash)/said"
        let tool = try h.dir.executable("bin/uv", script: "#!/bin/sh\necho \"$@\" > '\(log)'\n").path
        let cache = "\(h.places.home)/.cache/uv"
        #expect(await h.remover.clean(["torch"], in: cache, by: .uv, program: tool) == nil)
        #expect(try String(contentsOfFile: log, encoding: .utf8) == "cache clean --no-config --color never --cache-dir \(cache) torch\n")
        #expect(await h.remover.clean(["--force"], in: cache, by: .uv, program: tool) != nil)
        #expect(await h.remover.clean([], in: cache, by: .uv, program: tool) != nil)
        #expect(await h.remover.clean(["torch"], in: "\(h.places.home)/.cache", by: .uv, program: tool) != nil)
        let broken = try h.dir.executable("bin/bad", script: "#!/bin/sh\necho 'cache is in use' >&2\nexit 2\n").path
        #expect(await h.remover.clean(["torch"], in: cache, by: .uv, program: broken) == "uv: cache is in use")
    }
}

@Suite struct RemovalTests {
    @Test func aPartGoesAndComesBack() throws {
        let h = try Home()
        try h.file("Library/Caches/tool/old/a")
        try h.file("Library/Caches/tool/new/b")
        let r = h.remover.sweep([try h.item("Library/Caches/tool/old")])
        #expect(r.moved.count == 1 && !h.exists("Library/Caches/tool/old") && h.exists("Library/Caches/tool/new"))
        #expect(h.remover.restore(r.moved).back.count == 1 && h.exists("Library/Caches/tool/old/a"))
        // The old place is taken by now: nothing is written over.
        let again = h.remover.sweep([try h.item("Library/Caches/tool/old")])
        try h.file("Library/Caches/tool/old/newer")
        #expect(h.remover.restore(again.moved).refused.first?.why == "Its place is taken")
        #expect(h.exists("Library/Caches/tool/old/newer"))
    }

    @Test func whatChangedOrIsPrivateStays() throws {
        let h = try Home()
        try h.file("Library/Caches/a/x"); try h.file("Library/Mail/x"); try h.file("Documents/x"); try h.file(".ollama/models/x"); try h.file("real/sub/x")
        let old = try h.item("Library/Caches/a")
        try FileManager.default.moveItem(atPath: old.path, toPath: "\(h.places.home)/elsewhere")
        try h.file("Library/Caches/a/x")
        try FileManager.default.createSymbolicLink(atPath: "\(h.places.home)/link", withDestinationPath: "\(h.places.home)/real")
        var outside = old; outside.path = "/etc/hosts"
        let list = [old, outside, try h.item("Library/Mail"), try h.item("Documents"), try h.item(".ollama/models/x"), try h.item("link"), try h.item("link/sub")]
        let r = h.remover.sweep(list)
        #expect(r.moved.isEmpty && r.refused.count == list.count)
        #expect(r.refused.map(\.why).suffix(2) == ["This is a link now", "The path leads through a link"])
    }
}

@Suite struct ScaleAndWordTests {
    @Test func theCornerReachesEveryEnd() {
        for s in [Scale.whole, Scale(low: 5e6, high: 9e9)] {
            #expect(s.age(atX: 0) == 0 && s.age(atX: -3) == 0 && s.age(atX: 2) == 1096)
            #expect(s.bytes(atY: 0) == UInt64(s.low) && s.bytes(atY: -1) == UInt64(s.low))
            for size in s.sizes { #expect(s.bytes(atY: s.y(size)) == size) }
            for age in s.ages { #expect(s.age(atX: s.x(age)) == age) }
            #expect((2...6).contains(s.sizeLines().count))
        }
        #expect(Scale.floor(biggest: 90_000_000_000) == 20_000_000)
    }

    @Test func russianWords() {
        #expect(Amount.size(64_200_000_000) == "64.2 GB" && Amount.size(118_000_000_000) == "118 GB" && Amount.size(850_000_000) == "850 MB")
        #expect(Amount.size(12_000) == "12 KB" && Amount.size(1_500_000) == "1.5 MB" && Amount.size(1_000_000_000) == "1 GB")
        #expect(Amount.span(days: 1) == "1 day" && Amount.span(days: 12) == "12 days" && Amount.span(days: 800) == "2 years 2 months" && Amount.span(days: 213) == "7 months")
    }
}

@Suite struct JevTests {
    @Test func onlyNamesOfUnknownProgramFoldersAreSent() throws {
        let h = try Home()
        try h.file(".foo/models/secret.txt"); try h.file("Documents/private/x")
        let foo = try h.item(".foo", care: .unknown)
        #expect(Jev.wanted(foo, h.places)); #expect(!Jev.wanted(try h.item(".foo"), h.places))
        #expect(!Jev.wanted(try h.item("Documents/private", care: .unknown), h.places))
        let sent = String(decoding: try Jev(key: "k", places: h.places).body([foo]), as: UTF8.self)
        #expect(sent.contains("\"models\"") && sent.contains("\"home\"") && !sent.contains("secret") && !sent.contains(NSUserName() + "/") && !sent.contains("ahti-test"))
    }

    @Test func doubtStaysUnknownAndAnAnswerIsNeverMarked() throws {
        let reply = #"{"answers":{"f0":{"choice":"cache","probabilities":{"cache":0.9}},"f1":{"choice":"cache","probabilities":{"cache":0.5}},"f2":{"choice":"mixed","probabilities":{"mixed":0.4,"app_data":0.35}}}}"#
        let items = (0..<4).map { var i = Item(name: "\($0)", path: "/h/.\($0)", care: .unknown, bytes: 1); i.idle = 900; return i }
        let got = try Jev.apply(Data(reply.utf8), to: items)
        #expect(got.map(\.care) == [.regen, .unknown, .own, .unknown])
        #expect(got.allSatisfy { !$0.safe })
        #expect(throws: Jev.Failure.self) { try Jev.apply(Data("no".utf8), to: items) }
    }
}

@Suite struct SharingTests {
    func clone(_ h: Home, _ a: String, _ b: String) throws {
        let to = "\(h.places.home)/\(b)"
        try FileManager.default.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try #require(clonefile("\(h.places.home)/\(a)", to, 0) == 0)
    }
    func kids(_ h: Home, _ rel: String = "") throws -> [String: Big] {
        let big = try #require(Walker(progress: Tally(), keep: .children).survey(rel.isEmpty ? h.places.home : "\(h.places.home)/\(rel)"))
        return Dictionary(uniqueKeysWithValues: (big.kids + [big]).map { ($0.name, $0) })
    }

    @Test func aCloneGivesNothingBackUntilAllAreGone() throws {
        let h = try Home()
        try h.file("cache/lib", 1_000_000); try h.file("cache/own", 500_000)
        try clone(h, "cache/lib", "venv/lib")
        var k = try kids(h)
        let cache = try #require(k["cache"]), venv = try #require(k["venv"])
        #expect(venv.bytes >= 1_000_000 && venv.ties.free == 0)
        #expect(cache.ties.free >= 500_000 && cache.ties.free < 600_000)
        // Everything lies inside the home folder: the clones count once.
        #expect(try #require(k["home"]).ties.free == cache.bytes)
        try clone(h, "cache/lib", "cache/copy")
        k = try kids(h)
        #expect(try #require(k["cache"]).ties.free < 600_000)
        try FileManager.default.removeItem(atPath: "\(h.places.home)/venv")
        #expect(try #require(kids(h)["cache"]).ties.free == cache.bytes)
    }

    @Test func aChangedCloneOwnsWhatItChanged() throws {
        let h = try Home()
        try h.file("a/x", 4 << 20)
        try clone(h, "a/x", "b/x")
        let f = try FileHandle(forWritingTo: URL(fileURLWithPath: "\(h.places.home)/b/x"))
        try f.write(contentsOf: Data(repeating: 7, count: 1 << 20)); try f.synchronize(); try f.close()
        let k = try kids(h)
        #expect(k["b"]?.ties.free == 1 << 20)
    }

    @Test func hardLinksCountLikeClones() throws {
        let h = try Home()
        try h.file("a/x", 1_000_000)
        try FileManager.default.createDirectory(atPath: "\(h.places.home)/b", withIntermediateDirectories: true)
        try FileManager.default.linkItem(atPath: "\(h.places.home)/a/x", toPath: "\(h.places.home)/b/x")
        let k = try kids(h)
        #expect(k["a"]?.ties.free == 0 && k["b"]?.ties.free == 0 && k["home"]!.ties.free >= 1_000_000)
    }

    @Test func aPairMarkedTogetherIsCountedOnce() throws {
        let h = try Home()
        try h.file("cache/lib", 1_000_000)
        try clone(h, "cache/lib", "venv/lib")
        let k = try kids(h)
        func item(_ n: String) -> Item { Item(k[n]!, path: "/h/\(n)", rule: Rules.home(".cache/x", dir: true), now: 9_000_000_000) }
        let a = item("cache"), b = item("venv")
        #expect(a.shares && a.frees == 0 && !a.safe)
        #expect(Item.frees([a]) == 0 && Item.frees([a, b]) == a.bytes)
    }

    @Test func theFastWalkIsFollowedByTheTruthAboutClones() throws {
        let h = try Home()
        try h.file("cache/deep/lib", 1_000_000); try h.file("cache/own", 500_000); try h.file("lone", 300_000)
        try clone(h, "cache/deep/lib", "venv/lib"); try clone(h, "cache/deep/lib", "film")
        let fast = try #require(Walker(progress: Tally(), keep: .children, ties: false).survey(h.places.home)), slow = try kids(h)
        #expect(fast.kids.count == 4)
        for k in fast.kids {
            let exact = try #require(slow[k.name])
            #expect(k.bytes == exact.bytes && k.newest == exact.newest && k.ino == exact.ino && k.ties.free == k.bytes)
            // Asked on its own, a folder or a single file says the same as in the walk over everything.
            #expect(Walker.ties(of: "\(h.places.home)/\(k.name)", progress: Tally()) == exact.ties, "\(k.name)")
        }
        #expect(slow["film"]?.ties.free == 0 && slow["lone"]?.ties.free == slow["lone"]?.bytes)
        let stopped = Tally(); stopped.stop()
        #expect(Walker.ties(of: "\(h.places.home)/cache", progress: stopped) == nil && Walker.ties(of: "\(h.places.home)/none", progress: Tally()) == nil)
    }

    @Test func theAgeScaleFitsTheFolder() {
        func items(_ ages: [Int]) -> [Item] { ages.map { var i = Item(name: "\($0)", path: "/\($0)", care: .own, bytes: 1_000_000); i.idle = $0; return i } }
        let month = Scale.fitting(items([2, 12, 30]), whole: false)
        #expect(month.longest == 33 && month.x(30) > 0.9 && month.x(12) > 0.5)
        #expect(month.age(atX: 0) == 0 && month.ages.last == 30)
        #expect(Scale.fitting(items([0]), whole: false).longest == 7)
        #expect(Scale.fitting(items([40, 16_000]), whole: false).longest == 44)
        #expect(Scale.fitting(items([40]), whole: true).longest == 1096)
        for l in [7.0, 20, 33, 120, 500, 1096, 3000] {
            let s = Scale(low: 1e6, high: 1e9, longest: l), lines = s.ageLines().map { s.x($0.days) }
            #expect((2...6).contains(lines.count), "\(l)")
            #expect(zip(lines, lines.dropFirst()).allSatisfy { $1 - $0 > 0.1 })
        }
    }
}
