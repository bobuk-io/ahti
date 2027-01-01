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

/// Made-up apps and a made-up Homebrew beside the home folder.
extension Home {
    var root: String { (places.home as NSString).deletingLastPathComponent }
    /// The same places with a Homebrew to ask: an empty one owns nothing.
    var appPlaces: Places { var p = places; p.brew = [URL(fileURLWithPath: root + "/brew")]; return p }
    func apps(running: @escaping @Sendable () -> [Running]? = { [] }, copies: @escaping @Sendable (String) -> [String]? = { _ in [] }) -> Applications { Applications(places: appPlaces, running: running, copies: copies) }

    /// `at` is a path below the folder that holds `home` and `apps`.
    @discardableResult func app(_ at: String, _ id: String?, bytes: Int = 50_000) throws -> String {
        let path = "\(root)/\(at)"
        try FileManager.default.createDirectory(atPath: path + "/Contents/MacOS", withIntermediateDirectories: true)
        let info = ["CFBundleShortVersionString": "1.2"].merging(id.map { ["CFBundleIdentifier": $0] } ?? [:]) { a, _ in a }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: path + "/Contents/Info.plist"))
        try Data(count: bytes).write(to: URL(fileURLWithPath: path + "/Contents/MacOS/run"))
        return path
    }
    /// Homebrew's own note that the cask installed this app, and a brew that only does what `script` says. What it was
    /// called with lies in `brew.log`.
    func cask(_ token: String, _ app: String, prefix: String = "brew", script: String = "exit 0") throws {
        let record = "\(root)/\(prefix)/Caskroom/\(token)/1.2"
        try FileManager.default.createDirectory(atPath: record, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(record)/\((app as NSString).lastPathComponent)", withDestinationPath: app)
        _ = try dir.executable("\(prefix)/bin/brew", script: "#!/bin/sh\necho \"$0 $*\" >> '\(root)/brew.log'\n\(script)\n")
    }
    var brewed: String? { try? String(contentsOfFile: root + "/brew.log", encoding: .utf8) }
}

@Suite struct ApplicationTests {
    @Test func everyCopyIsListedAndNothingOfTheSystem() throws {
        let h = try Home()
        let tools = [try h.app("apps/Tool.app", "com.acme.tool"), try h.app("apps/Suite/Tool.app", "com.acme.tool"), try h.app("home/Applications/Tool.app", "com.acme.old")]
        let nameless = try h.app("apps/Nameless.app", nil), broken = try h.app("apps/Broken.app", "com.acme.broken")
        try Data("?".utf8).write(to: URL(fileURLWithPath: broken + "/Contents/Info.plist"))
        try h.app("apps/Player.app", "com.apple.player"); try h.app("apps/Safari.app", nil); try h.app("apps/Ahti.app", "IO.bobuk.ahti")
        try h.app("apps/Tool.app/Contents/Helpers/Inner.app", "com.acme.inner"); try h.app("apps/Suite/Deep/Deeper.app", "com.acme.deeper")
        try FileManager.default.createSymbolicLink(atPath: h.places.apps + "/Link.app", withDestinationPath: tools[0])
        // Of two copies only the one whose helper runs is in use.
        let got = h.apps { [Running(path: tools[1] + "/Contents/MacOS/helper")] }.list()
        #expect(Set(got.apps.map(\.path)) == Set(tools + [nameless, broken]) && got.closed.isEmpty)
        #expect(got.apps.filter { $0.runs == true }.map(\.path) == [tools[1]])
        #expect(got.apps.allSatisfy { $0.size == .asking && $0.method == nil })
        // A deeper app is not offered, but its files are its own.
        #expect(got.inventory.isComplete && got.inventory.applications.contains { $0.url.path.hasSuffix("Deeper.app") })
        // No answer is no answer.
        #expect(h.apps { nil }.list().apps.allSatisfy { $0.runs == nil })
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: h.places.apps + "/Suite")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h.places.apps + "/Suite") }
        let less = h.apps().list()
        #expect(less.closed == [h.places.apps + "/Suite"] && !less.inventory.isComplete && less.apps.count == 4)
    }

    @Test func theOrderIsAlwaysTheSameAndAnUnknownSizeIsNotSmall() {
        func app(_ path: String, _ size: InstalledApp.Size) -> InstalledApp {
            var a = InstalledApp(path: path, bundle: InstalledApplication(url: URL(fileURLWithPath: path), identity: .none), dev: 0, ino: 0)
            a.size = size
            return a
        }
        let all = [app("/b/Notes.app", .unknown), app("/a/Tool 10.app", .known(5)), app("/a/notes.app", .known(0)), app("/b/Tool 9.app", .known(5)), app("/b/Ärger.app", .asking)]
        func order(_ o: AppOrder, _ list: [InstalledApp]) -> [String] { o.sorted(list).map(\.path) }
        #expect(order(.name, all) == ["/b/Ärger.app", "/a/notes.app", "/b/Notes.app", "/b/Tool 9.app", "/a/Tool 10.app"])
        #expect(order(.size, all) == ["/b/Tool 9.app", "/a/Tool 10.app", "/a/notes.app", "/b/Ärger.app", "/b/Notes.app"])
        #expect(order(.folder, all) == ["/a/notes.app", "/a/Tool 10.app", "/b/Ärger.app", "/b/Notes.app", "/b/Tool 9.app"])
        for o in AppOrder.allCases { #expect(order(o, all.reversed()) == order(o, all)) }
        #expect(InstalledApp.search(all, "note").map(\.path) == ["/b/Notes.app", "/a/notes.app"] && InstalledApp.search(all, " ").count == 5 && InstalledApp.search(all, "zzzz").isEmpty)
    }

    /// Only a clear answer opens a way, and there is never another one instead.
    @Test func theWayOutIsKnownOrThereIsNone() throws {
        let h = try Home()
        func way(_ path: String, _ apps: Applications? = nil) throws -> AppMethod { (apps ?? h.apps()).method(of: try #require(h.apps().list().apps.first { $0.path == path })) }
        func isUnknown(_ m: AppMethod) -> Bool { if case .unknown = m { true } else { false } }
        let plain = try h.app("apps/Plain.app", "com.acme.plain"), brewed = try h.app("apps/Brewed.app", "com.acme.brewed"), twice = try h.app("apps/Twice.app", "com.acme.twice")
        let strange = try h.app("apps/Strange.app", "com.acme.strange"), broken = try h.app("apps/Broken.app", "com.acme.broken")
        try Data("?".utf8).write(to: URL(fileURLWithPath: broken + "/Contents/Info.plist"))
        #expect(try way(plain) == .trash)
        try h.cask("brewed", brewed); try h.cask("twice", twice); try h.cask("twice-beta", twice); try h.cask("--zap", strange)
        // Another app with the name of a cask's app is not that app.
        #expect(try way(try h.app("home/Applications/Brewed.app", "com.acme.brewed")) == .trash)
        guard case .homebrew(let install) = try way(brewed) else { Issue.record("no owner"); return }
        #expect(Tool.brew.command(install) == "\(h.root)/brew/bin/brew uninstall --cask brewed")
        for path in [twice, strange, broken] { #expect(isUnknown(try way(path)), "\(path)") }
        #expect(isUnknown(try way(plain, Applications(places: h.places, running: { [] }, copies: { _ in [] }))), "no Homebrew to ask")
        try FileManager.default.removeItem(atPath: h.root + "/brew/bin/brew")
        #expect(isUnknown(try way(brewed)))
        guard case .refused = try way(try h.app("home/Applications/Utilities/Tool.app", "com.acme.util")) else { Issue.record("Utilities"); return }
    }

    @Test func onlyWhatSurelyBelongsToTheAppIsOffered() throws {
        let h = try Home(), id = "com.acme.tool", lib = "\(h.places.home)/Library"
        let app = try h.app("apps/Tool.app", id)
        for rel in ["Preferences/\(id).plist", "Saved Application State/\(id).savedState/w", "Caches/\(id)/c", "Logs/\(id).log", "Application Support/\(id)/d", "Application Support/Tool/d",
                    "Group Containers/group.\(id)/d", "Containers/group.\(id)/d", "Caches/\(id).beta/c"] { try h.file("Library/\(rel)", 20_000) }
        try h.note("Library/Containers/\(id)", id)
        func files(_ apps: Applications) throws -> AppFiles { apps.files(of: try #require(h.apps().list().apps.first { $0.path == app })) }
        let got = try files(h.apps())
        func of(_ kind: AppFiles.Kind) -> Set<String> { Set(got.of(kind).map { String($0.id.dropFirst(lib.count + 1)) }) }
        #expect(of(.settings) == ["Preferences/\(id).plist", "Saved Application State/\(id).savedState"])
        #expect(of(.caches) == ["Caches/\(id)", "Logs/\(id).log"] && of(.data) == ["Application Support/\(id)", "Containers/\(id)"])
        #expect(Set(got.kept.map(\.path)) == ["\(lib)/Containers/group.\(id)", "\(lib)/Caches/\(id).beta"] && got.kept.allSatisfy { !$0.why.isEmpty })
        // A copy deep in a folder, one on another disk, and no answer about copies: nothing is surely its own.
        let far = try h.app("elsewhere/Tool.app", id)
        #expect(try files(h.apps(copies: { _ in [far] })).found.isEmpty)
        #expect(try files(h.apps(copies: { _ in nil })).found.isEmpty)
        #expect(try files(h.apps(copies: { _ in [app, app + "/Contents/Inner.app", app + "/../.Trash/Tool.app"] })).found.count == 6)
        try h.app("apps/Suite/Old/Older/Tool.app", id)
        #expect(try files(h.apps()).found.isEmpty)
    }
}

@Suite struct RuleTests {
    /// For an app that goes, its settings may go too; for everything else `mayRemove` stays as it was.
    @Test func anAppTakesOnlyItsOwnPlaces() {
        for rel in ["Library/Preferences/com.acme.tool.plist", "Library/Preferences/ByHost/com.acme.tool.1.plist", "Library/Saved Application State/com.acme.tool.savedState"] { #expect(Rules.mayRemoveWithApp(rel) && !Rules.mayRemove(rel), "\(rel)") }
        for rel in ["Library/Caches/com.acme.tool", "Library/Logs/com.acme.tool.log", "Library/Containers/com.acme.tool"] { #expect(Rules.mayRemoveWithApp(rel)) }
        for rel in ["Library/Preferences", "Library/Preferences/com.apple.dock.plist", "Library/Preferences/sub/com.acme.tool.plist", "Library/Preferences/../com.acme.tool.plist", "Library/Containers/com.apple.mail", "Library/Caches/com.acme.tool/part",
                    "Library/Group Containers/group.com.acme.tool", "Library/LaunchAgents/com.acme.tool.plist", "Library/Mail/com.acme.tool", "Documents/com.acme.tool", "Library/Caches"] { #expect(!Rules.mayRemoveWithApp(rel), "\(rel)") }
        for rel in ["Tool.app", "Suite", "Suite/Tool.app"] { #expect(Rules.mayRemoveShared(rel)) }
        for rel in ["", "Safari.app", "Utilities", "Utilities/Tool.app", "Suite/notes", "Suite/Deep/Tool.app", "Tool.app/Inner.app", "../Tool.app"] { #expect(!Rules.mayRemoveShared(rel), "\(rel)") }
    }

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
    /// Between the list and the move an app can be replaced, started, taken over by Homebrew or get a second copy.
    @Test func anAppAndItsFilesAreLookedAtAgain() throws {
        let h = try Home(), id = "com.acme.tool", settings = "Library/Preferences/\(id).plist", data = "Library/Application Support/\(id)"
        let path = try h.app("apps/Suite/Tool.app", id)
        try h.file(settings); try h.file("\(data)/d")
        let apps = h.apps(), app = try #require(apps.list().apps.first), files = apps.files(of: app).found, remover = h.remover
        func why<T>(_ r: Result<T, AppDoubt>) -> AppDoubt? { if case .failure(let d) = r { d } else { nil } }
        #expect(files.count == 2)
        #expect(why(remover.sweep(app, by: h.apps { [Running(path: path + "/Contents/MacOS/run")] })) == .runs)
        #expect(why(remover.sweep(app, by: h.apps { [Running(path: "/private/var/folders/x/AppTranslocation/1/d/Tool.app", id: id)] })) == .runs)
        #expect(why(remover.sweep(app, by: h.apps { nil })) != nil)
        #expect(why(remover.sweep(files[0], of: app, by: apps)) != nil, "a file never goes before its app")
        try h.cask("tool", path)
        #expect(why(remover.sweep(app, by: apps)) != nil && h.brewed == nil, "Homebrew owns it now")
        try FileManager.default.removeItem(atPath: h.root + "/brew")
        try FileManager.default.moveItem(atPath: path, toPath: h.root + "/aside")
        try h.app("apps/Suite/Tool.app", id)
        #expect(why(remover.sweep(app, by: apps)) != nil, "another app in the same place")
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.moveItem(atPath: h.root + "/aside", toPath: path)
        // The ordinary way refuses settings; only with their app they go, and they come back.
        #expect(remover.refuse(try h.item(settings)) != nil)
        let gone = try remover.sweep(app, by: apps).get()
        let other = try h.app("apps/Other.app", id)
        #expect(why(remover.sweep(files[0], of: app, by: apps)) != nil, "a second copy uses it")
        try FileManager.default.removeItem(atPath: other)
        let moved = try files.map { try remover.sweep($0, of: app, by: apps).get() }
        #expect(!h.exists(settings) && !h.exists(data) && !FileManager.default.fileExists(atPath: path))
        #expect(remover.restore(moved + [gone]).back.count == 3 && h.exists(settings) && h.exists("\(data)/d") && FileManager.default.fileExists(atPath: path))
    }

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

extension RemovalTests {
    /// A group of equal files in a folder of its own, found by the search.
    func twins(_ h: Home, _ search: DuplicateSearch, _ names: [String] = ["a/1", "b/2"]) async throws -> [DuplicateFile] {
        for n in names { try h.write(n, DuplicateTests.whole) }
        return try #require(await search.run(least: 600_000)?.groups.first).files
    }
    func why(_ o: Remover.DuplicateOutcome) -> String? { if case .refused(let doubt) = o { doubt.why } else { nil } }

    @Test func anEqualFileGoesOnlyAfterANewLookAtBoth() async throws {
        let stays = "The copy that stays, “2”, did not pass the check. "
        func at(_ h: Home, _ rel: String) -> String { "\(h.places.home)/\(rel)" }
        // What happens between the search and the click, and what is said then. "a/1" is to go, "b/2" to stay.
        let cases: [(String, (Home) throws -> Void)] = [
            ("Changed since the search", { try $0.write("a/1", DuplicateTests.whole + Data([1])) }),
            (stays + "Another file stands in its place", { try FileManager.default.removeItem(atPath: at($0, "b/2")); try $0.write("x", DuplicateTests.whole); rename(at($0, "x"), at($0, "b/2")) }),
            (stays + "No longer there", { unlink(at($0, "b/2")) }),
            (stays + "Cannot be read", { chmod(at($0, "b/2"), 0) }),
            ("The path leads through a link", { rename(at($0, "a"), at($0, "real")); symlink(at($0, "real"), at($0, "a")) }),
            ("Ahti does not touch this folder", { try $0.file("a/pyvenv.cfg", 1) }),
            // The date and the size are the old ones: only the contents tell.
            ("The contents are no longer the same", { h in
                var st = stat(); try #require(stat(at(h, "a/1"), &st) == 0)
                let f = try #require(FileHandle(forWritingAtPath: at(h, "a/1"))); try f.seek(toOffset: 300_000); f.write(Data([9, 9, 9, 9, 9, 9, 9, 9])); try f.close()
                var times = [st.st_atimespec, st.st_mtimespec]; utimensat(AT_FDCWD, at(h, "a/1"), &times, 0)
            }),
        ]
        for (said, change) in cases {
            let h = try Home(), search = DuplicateSearch(places: h.places), two = try await twins(h, search)
            try change(h)
            #expect(why(await h.remover.sweep(two[0], keeping: [two[1]], by: search)) == said)
            #expect(try FileManager.default.contentsOfDirectory(atPath: h.trash).isEmpty, "\(said)")
        }
        // A file that is only in the cloud by now is not opened for the check either.
        let h = try Home(), w = Watch(), two = try await twins(h, w.search(h.places)), opened = w.opened.count
        w.away = ["b/2"]
        #expect(why(await h.remover.sweep(two[0], keeping: [two[1]], by: w.search(h.places))) == stays + "Its contents are only in the cloud now" && w.opened.count == opened)
        w.away = []
        for kept in [[], [two[0]]] { #expect(why(await h.remover.sweep(two[0], keeping: kept, by: w.search(h.places))) == "No other copy would stay") }
        // Untouched, it goes; and it never comes back over something new.
        guard case .moved(let moved) = await h.remover.sweep(two[0], keeping: [two[1]], by: w.search(h.places)) else { Issue.record("it did not go"); return }
        #expect(!h.exists("a/1") && h.exists("b/2") && w.policies == [1])
        try h.write("a/1", Data("new".utf8))
        #expect(h.remover.restore([moved]).refused.first?.why == "Its place is taken")
        #expect(try Data(contentsOf: URL(fileURLWithPath: two[0].path)) == Data("new".utf8))
        unlink(two[0].path)
        #expect(h.remover.restore([moved]).back.count == 1)
        #expect(try Data(contentsOf: URL(fileURLWithPath: two[0].path)) == DuplicateTests.whole)
    }

    /// Each of them believes that the other file stays.
    @Test func callsAtTheSameTimeLeaveOneCopy() async throws {
        let h = try Home(), search = DuplicateSearch(places: h.places), all = try await twins(h, search, ["a/1", "b/2", "c/3"]), remover = h.remover
        let got = await withTaskGroup(of: Bool.self) { group in
            for (i, f) in (all + all).enumerated() { group.addTask { if case .moved = await remover.sweep(f, keeping: [all[(i + 1) % 3]], by: search) { true } else { false } } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect((1...2).contains(got) && all.count { FileManager.default.fileExists(atPath: $0.path) } == 3 - got)
        // One file with two names goes with both of them, and both come back.
        let two = try Home(); try two.write("a/1", DuplicateTests.whole); try two.write("b/2", DuplicateTests.whole)
        try FileManager.default.linkItem(atPath: "\(two.places.home)/a/1", toPath: "\(two.places.home)/a/name")
        let again = DuplicateSearch(places: two.places), pair = try #require(await again.run(least: 1)?.groups.first).files
        guard case .moved(let moved) = await two.remover.sweep(pair[0], keeping: [pair[1]], by: again) else { Issue.record("it did not go"); return }
        #expect(!two.exists("a/1") && !two.exists("a/name") && moved.item.frees == moved.item.bytes)
        #expect(two.remover.restore([moved]).back.count == 1 && two.exists("a/1") && two.exists("a/name"))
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
    @Test func onlyNamesOfUnknownProgramFoldersAreSent() async throws {
        let h = try Home()
        try h.file(".foo/models/secret.txt"); try h.file("Documents/private/x")
        let foo = try h.item(".foo", care: .unknown)
        #expect(Jev.wanted(foo, h.places)); #expect(!Jev.wanted(try h.item(".foo"), h.places))
        #expect(!Jev.wanted(try h.item("Documents/private", care: .unknown), h.places))
        let sent = String(decoding: try Jev(key: "k", places: h.places).body([foo]), as: UTF8.self)
        // What the search for equal files reads and finds out stays here.
        let marker = "MARK-7f3a-contents", twin = try h.write(".foo/models/twin", Data((marker + String(repeating: "x", count: 70_000)).utf8)); try h.write("Documents/a/pair-one", Data(contentsOf: URL(fileURLWithPath: twin))); try h.write("Documents/b/pair-two", Data(contentsOf: URL(fileURLWithPath: twin)))
        let groups = try #require(await DuplicateSearch(places: h.places).run(least: 1)).groups
        #expect(groups.map(\.files.count) == [2])
        let after = String(decoding: try Jev(key: "k", places: h.places).body([foo]), as: UTF8.self)
        for secret in [marker, "xxxx", "pair-one", "pair-two", "70018", "sha", "equal", "duplicate"] { #expect(!after.lowercased().contains(secret.lowercased()), "\(secret)") }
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

    /// Equal files: what of their blocks nothing else holds, alone, in a group and across groups.
    @Test func equalFilesGiveBackOnlyWhatNothingElseHolds() async throws {
        let h = try Home(), fm = FileManager.default
        func at(_ rel: String) -> String { "\(h.places.home)/\(rel)" }
        func fill(_ set: String, _ seed: Int, _ size: Int, _ names: [String]) throws { for n in names { try h.write("\(set)/\(n)", Heap.bytes(seed, size)) } }
        // Apart; a clone in the group; a clone outside of it; another name outside of it; one file with two names; a pair of such names alone.
        try fill("apart", 1, 1_000_000, ["1", "2", "3"])
        try fill("clones", 2, 1_100_000, ["1", "3"]); try clone(h, "clones/1", "clones/2")
        try fill("held", 3, 1_200_000, ["1", "2"]); try clone(h, "held/1", "Library/Caches/keep"); try clone(h, "held/2", "Public/keep")
        try fill("linked", 4, 1_300_000, ["1", "2"]); try fm.createDirectory(atPath: at("Public"), withIntermediateDirectories: true); try fm.linkItem(atPath: at("linked/1"), toPath: at("Public/name"))
        try fill("names", 5, 1_400_000, ["1", "3"]); try fm.linkItem(atPath: at("names/1"), toPath: at("names/2"))
        try fill("alone", 6, 1_500_000, ["1"]); try fm.linkItem(atPath: at("alone/1"), toPath: at("alone/2"))
        let got = try #require(await DuplicateSearch(places: h.places).run(least: 1_000_000)).groups
        func group(_ set: String) throws -> DuplicateGroup { try #require(got.first { $0.id.hasPrefix(at(set)) }) }
        func file(_ rel: String) throws -> DuplicateFile { try #require(got.flatMap(\.files).first { $0.paths.contains(at(rel)) }) }
        func disk(_ rel: String) throws -> UInt64 { var st = stat(); try #require(lstat(at(rel), &st) == 0); return UInt64(st.st_blocks) * 512 }
        // Sorted by what is certain, and two names of one file are no pair.
        #expect(got.map { ($0.id as NSString).deletingLastPathComponent.dropFirst(h.places.home.count + 1) } == ["apart", "names", "linked", "clones", "held"])
        let apart = try disk("apart/1"), clones = try disk("clones/1"), linked = try disk("linked/2"), names = try disk("names/1")
        #expect(try group("apart").potential == Reclaim(bytes: 2 * apart) && group("clones").potential == Reclaim(bytes: clones), "three files, but the blocks of two")
        #expect(try group("held").potential == Reclaim() && group("linked").potential == Reclaim(bytes: linked) && group("names").potential == Reclaim(bytes: names))
        #expect(try file("clones/1").reclaim.bytes == 0 && file("clones/3").reclaim.bytes == clones && file("linked/1").reclaim.bytes == 0 && file("linked/1").hasOtherNames)
        #expect(try file("names/2").paths == [at("names/1"), at("names/2")] && file("names/1").reclaim.bytes == names && !file("names/1").hasOtherNames)
        // Nothing is marked at first; two clones together count once, and groups add up.
        var choice = DuplicateChoice(got)
        #expect(choice.selected.isEmpty && DuplicateFile.reclaim(choice.selected) == Reclaim())
        choice.toggle(at("clones/1"))
        #expect(DuplicateFile.reclaim(choice.selected) == Reclaim())
        choice.toggle(at("clones/2")); choice.toggle(at("apart/3"))
        #expect(DuplicateFile.reclaim(choice.selected) == Reclaim(bytes: clones + apart))
        // Unknown stays unknown, beside what is known too, and is not taken for the size.
        var dark = try file("apart/1"); dark.ties = nil
        #expect(dark.reclaim == Reclaim(unknown: 1) && dark.reclaim.text == "not known" && dark.item.frees == 0)
        #expect(try DuplicateFile.reclaim([dark, file("apart/2")]) == Reclaim(bytes: apart, unknown: 1) && DuplicateGroup([dark, dark, file("apart/2")]).potential == Reclaim(bytes: apart, unknown: 1))
        // The same numbers on another volume are another file.
        var a = Ties(), b = Ties()
        a.add(disk: 10, own: 0, cloneID: 5, clones: 2, ino: 1, links: 1, dev: 1); b.add(disk: 10, own: 0, cloneID: 5, clones: 2, ino: 2, links: 1, dev: 2)
        a.merge(b)
        #expect(a.free == 0)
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

/// The same tree each time: many small files among which nothing is compared, and big ones of a few sizes.
struct Heap {
    var small = 200, folders = 20, sets = 3, size = 120_000
    static let large = Heap(small: 60_000, folders: 3000, sets: 40, size: 12_000_000)
    var words: String { "\(small) small files in \(folders) folders; \(sets) sets of \(size) bytes, each 3 equal files, 1 that differs at its start and 1 that differs only between the samples" }

    static func bytes(_ seed: Int, _ count: Int) -> Data {
        var x = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1, out = [UInt64](repeating: 0, count: count / 8 + 1)
        for i in out.indices { x ^= x << 13; x ^= x >> 7; x ^= x << 17; out[i] = x }
        return out.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: count) }
    }
    /// Leaves a tree that is there already as it is, so that two versions of the app read the same one.
    func build(at home: String) throws {
        guard !FileManager.default.fileExists(atPath: home + "/ready") else { return }
        func write(_ rel: String, _ data: Data) throws {
            let to = URL(fileURLWithPath: "\(home)/\(rel)")
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: to)
        }
        for i in 0..<small { try write("work/a\(i % 50)/b\(i % folders)/f\(i)", Self.bytes(i, 100 + i % 5000)) }
        for s in 0..<sets {
            // Every set has a size of its own, so only its own files meet.
            let whole = Self.bytes(1_000_000 + s, size + s * 8)
            for (n, folder) in ["Movies", "Documents/copies", "work/old"].enumerated() { try write("\(folder)/set\(s)-\(n)", whole) }
            var head = whole, middle = whole
            head[10] ^= 1; middle[size / 3] ^= 1
            try write("Movies/head\(s)", head); try write("Movies/middle\(s)", middle)
        }
        try write("ready", Data())
    }
}

/// Watches how a search reaches the contents of files, and can get in its way.
final class Watch: @unchecked Sendable {
    private let lock = NSLock()
    private var _opened: [String] = [], _reads: [(path: String, count: Int)] = [], _policies: Set<Int32> = []
    var opened: [String] { lock.withLock { _opened } }
    var reads: [(path: String, count: Int)] { lock.withLock { _reads } }
    /// What the reading threads do with a file that is only in the cloud; 1 is "never download".
    var policies: Set<Int32> { lock.withLock { _policies } }
    /// Files that are to look as if they were only in the cloud.
    var away: Set<String> = []
    /// Called before each read with the path and the number of reads so far.
    var before: (String, Int) -> Void = { _, _ in }
    func bytes(_ end: String) -> Int { reads.filter { $0.path.hasSuffix(end) }.reduce(0) { $0 + $1.count } }

    func search(_ places: Places) -> DuplicateSearch {
        var s = DuplicateSearch(places: places)
        let real = DuplicateSearch.Disk()
        s.disk.isAway = { real.isAway($0, $1) || self.away.contains($0) }
        s.disk.open = { path in
            let policy = getiopolicy_np(3, 1)
            self.lock.withLock { self._opened.append(path); self._policies.insert(policy) }
            return real.open(path)
        }
        s.disk.read = { path, fd, to, count, at in
            let n = self.lock.withLock { self._reads.append((path, count)); return self._reads.count }
            self.before(path, n)
            return real.read(path, fd, to, count, at)
        }
        return s
    }
}

extension Home {
    @discardableResult func write(_ rel: String, _ data: Data, age: Int = 0) throws -> String {
        let path = try file(rel, 0)
        try data.write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 - Double(age * day))], ofItemAtPath: path)
        return path
    }
    /// The groups by the paths below the home folder.
    func names(_ got: DuplicateResult?) -> [[String]]? { got?.groups.map { $0.files.map { String($0.path.dropFirst(places.home.count + 1)) } } }
}

@Suite struct DuplicateTests {
    static let size = 600_000, whole = Heap.bytes(7, 600_000)
    func changed(at i: Int, _ data: Data = whole) -> Data { var d = data; d[i] ^= 1; return d }

    @Test func onlyWholeEqualContentsMakeAGroup() async throws {
        let h = try Home(), w = Watch(), n = Self.size
        try h.write("Movies/film.mov", Self.whole, age: 3); try h.write("Documents/old/other name.txt", Self.whole, age: 90)
        try h.write("Movies/head", changed(at: 5)); try h.write("Movies/middle", changed(at: 200_000)); try h.write("longer", Self.whole + Data([1]))
        try h.write("a.txt", Data("same".utf8)); try h.write("b.txt", Data("same".utf8)); try h.write("c.txt", Data("mase".utf8))
        try h.write("none", Data()); try h.write("work/nothing", Data())
        let p = DuplicateProgress(), got = await w.search(h.places).run(least: UInt64(n), progress: p)
        #expect(h.names(got) == [["Documents/old/other name.txt", "Movies/film.mov"]], "far below the 200 MB of the map")
        // What differs in a sample is not read further, what differs elsewhere only as far as that, and what is equal to its end.
        let samples = 3 * DuplicateSearch.sample
        #expect(w.bytes("head") == samples && w.bytes("middle") == samples + DuplicateSearch.chunk && w.bytes("film.mov") == samples + n && w.bytes("other name.txt") == samples + n)
        #expect(w.bytes("longer") == 0 && w.reads.allSatisfy { $0.count <= DuplicateSearch.chunk } && p.count.read == UInt64(w.reads.reduce(0) { $0 + $1.count }))
        #expect(w.reads.firstIndex { $0.count > DuplicateSearch.sample }! >= 12, "all samples come first")
        #expect(p.count.files == 10 && p.count.skipped == [.small: 5])
        // The limit itself counts, one byte more does not; zero takes empty files too.
        #expect(h.names(await w.search(h.places).run(least: UInt64(n + 1))) == [])
        #expect(h.names(await w.search(h.places).run(least: 4))?.count == 2)
        #expect(Set(try #require(h.names(await w.search(h.places).run(least: 0)))) == [["Documents/old/other name.txt", "Movies/film.mov"], ["a.txt", "b.txt"], ["none", "work/nothing"]])
        #expect(DuplicateSearch.usual == 10_000_000 && DuplicateSearch.room == 8 << 20)
    }

    /// More files than are open at one time.
    @Test func manyFilesOfOneSizeAreComparedInTurns() async throws {
        let h = try Home(), other = changed(at: 100_000)
        for i in 0..<20 { try h.write("a/\(i + 10)", Self.whole) }
        for i in 0..<9 { try h.write("b/\(i)", other) }
        for i in 0..<4 { try h.write("c/\(i)", changed(at: 300_000 + i * 9)) }
        #expect(Set(try #require(h.names(await Watch().search(h.places).run(least: 1)))) == [(0..<20).map { "a/\($0 + 10)" }, (0..<9).map { "b/\($0)" }])
    }

    @Test func prohibitedPlacesAreNeverRead() async throws {
        let h = try Home(), w = Watch(), one = Data("the same text everywhere".utf8), fine = ["mine/x", "mine/target/x", "Documents/deep/er/x"]
        let closed = ["p/node_modules/a/x", "p/deep/node_modules/x", "p/.build/x", "rust/in/target/debug/x", "site/.next/x", "py/env/lib/x", "Library/Caches/a/x", "Library/Application Support/Foo/x", "Library/x", "Library/Mail/x",
                      ".cargo/registry/x", ".m2/repository/x", "go/pkg/mod/x", "go/bin/x", "miniconda3/pkgs/x", "p/.git/x", "bare/x", ".claude/projects/x", ".codex/x", ".ssh/x", ".config/x", "Public/x", "p/.hidden", "p/.venv/x",
                      "Applications/A.app/Contents/x", "Applications/tool", "p/B.app/x", "Pictures/All.photoslibrary/originals/x", "p/Note.rtfd/x", "p/marked/in/x", "p/unseen/x", "mine/tagged/x", "vm/m.utm/x", "p/DerivedData/x"]
        for f in fine + closed + ["mine/away", "mine/veiled"] { try h.write(f, one) }
        for f in ["rust/in/Cargo.toml", "p/Package.swift", "site/package.json", "py/env/pyvenv.cfg", "bare/HEAD", "bare/objects/1", "bare/refs/1", "mine/tagged/CACHEDIR.TAG"] { try h.file(f, 1) }
        func at(_ rel: String) -> String { "\(h.places.home)/\(rel)" }
        // A folder that Finder was told to open as a document, a hidden one, a file that is hidden, and links.
        var info = [UInt8](repeating: 0, count: 32); info[8] = 0x20
        try #require(setxattr(at("p/marked"), "com.apple.FinderInfo", &info, 32, 0, 0) == 0)
        for f in ["p/unseen", "mine/veiled"] { try #require(chflags(at(f), UInt32(UF_HIDDEN)) == 0) }
        try FileManager.default.createSymbolicLink(atPath: at("mine/link"), withDestinationPath: at("mine/x")); try FileManager.default.createSymbolicLink(atPath: at("mine/way"), withDestinationPath: at("p/.git"))
        w.away = ["mine/away"]
        let p = DuplicateProgress(), got = await w.search(h.places).run(least: 2, progress: p)
        #expect(h.names(got) == [fine.sorted()])
        #expect(Set(w.opened) == Set(fine.map(at)), "nothing else is opened")
        #expect(w.policies == [1], "no reading thread may download anything")
        #expect(p.count.skipped[.cloud] == 1 && p.count.skipped[.link] == 2 && p.count.skipped[.package] == 5 && [.rebuilt, .program, .hidden].allSatisfy { p.count.skipped[$0] ?? 0 > 3 }, "\(p.count.skipped)")
        // The same places are closed to the last check, each with its own look at the disk.
        for f in closed + ["mine/away", "mine/veiled", "mine/link", "mine/way/x"] {
            var st = stat(); _ = stat(at(f), &st)
            #expect(w.search(h.places).refuse(DuplicateFile(paths: [at(f)], state: FileState(st))) != nil, "\(f)")
        }
        let first = try #require(got?.groups.first?.files.first)
        #expect(w.opened.count == fine.count && w.search(h.places).refuse(first) == nil)
    }

    @Test func whatMovesUnderTheSearchIsLeftOut() async throws {
        let h = try Home(), w = Watch(), names = ["grows", "back", "swapped", "goes", "closed", "fine"]
        // Every pair has a size of its own.
        for (i, n) in names.enumerated() { for c in ["1", "2"] { try h.write("\(n)/\(c)", Heap.bytes(i, 100_000 + i)) } }
        func at(_ rel: String) -> String { "\(h.places.home)/\(rel)" }
        // Hidden, so that the search itself does not meet it on the way.
        try h.write(".other", Heap.bytes(9, 100_002)); chmod(at("closed/1"), 0)
        let once = NSLock(); nonisolated(unsafe) var done: Set<String> = []
        w.before = { path, _ in
            guard path.hasSuffix("/1"), once.withLock({ done.insert(path).inserted }) else { return }
            var st = stat(); stat(path, &st)
            switch (path as NSString).deletingLastPathComponent.split(separator: "/").last {
            case "grows": if let f = FileHandle(forWritingAtPath: path) { f.seekToEndOfFile(); f.write(Data([1])); try? f.close() }
            // The same size and the old date again.
            case "back":
                if let f = FileHandle(forWritingAtPath: path) { f.write(Data([1, 2, 3])); try? f.close() }
                var times = [st.st_atimespec, st.st_mtimespec]; utimensat(AT_FDCWD, path, &times, 0)
            case "swapped": rename(at(".other"), path)
            case "goes": unlink(path)
            default: break
            }
        }
        let p = DuplicateProgress()
        #expect(h.names(await w.search(h.places).run(least: 100_000, progress: p)) == [["fine/1", "fine/2"]])
        #expect(p.count.skipped == [.hidden: 1, .changed: 2, .replaced: 1, .vanished: 1, .unreadable: 1])
    }

    @Test func aStopEndsBetweenTwoPiecesAndTellsNothing() async throws {
        let h = try Home(), w = Watch()
        for f in ["a", "b", "c"] { try h.write(f, Self.whole + Self.whole + Self.whole) }
        let search = w.search(h.places), task = Task.detached { await search.run(least: 1) }
        w.before = { _, n in if n == 13 { task.cancel() } }
        #expect(await task.value == nil)
        // The piece on its way arrives, and nothing is read once the search has come back.
        #expect(w.reads.count == 13)
    }

    /// `AHTI_BENCH_HOME=<an empty folder> swift test --filter DuplicateTests/measure` takes the big tree and keeps it.
    @Test func measure() async throws {
        let kept = ProcessInfo.processInfo.environment["AHTI_BENCH_HOME"], h = try Home(), heap = kept == nil ? Heap() : .large
        let places = Places(home: kept ?? h.places.home, apps: h.places.apps)
        try heap.build(at: places.home)
        var times: [Double] = [], files = 0
        for _ in 0..<(kept == nil ? 1 : 9) {
            let p = Tally(), began = ContinuousClock.now
            _ = scan(places, progress: p)
            times.append((ContinuousClock.now - began) / .milliseconds(1)); files = p.count.files
        }
        let w = Watch(), p = DuplicateProgress(), least = UInt64(heap.size), began = ContinuousClock.now
        let got = try #require(await w.search(places).run(least: least, progress: p)), took = ContinuousClock.now - began
        #expect(got.groups.count == heap.sets && got.groups.allSatisfy { $0.files.count == 3 })
        #expect(w.reads.allSatisfy { $0.count <= DuplicateSearch.chunk } && !w.opened.contains { $0.contains("/work/a") }, "small files are never opened")
        guard kept != nil else { return }
        // Stopped in the middle of the comparison.
        let s = Watch(), q = DuplicateProgress(), search = s.search(places), task = Task.detached { await search.run(least: least, progress: q) }
        while q.count.stage != .comparing || q.count.read < 200_000_000 { try await Task.sleep(for: .milliseconds(1)) }
        let stop = ContinuousClock.now
        task.cancel()
        #expect(await task.value == nil)
        let latency = ContinuousClock.now - stop
        print("BENCH \(heap.words)\nBENCH ordinary scan of \(files) files, ms: \(times.map { Int($0) }), median \(Int(times.sorted()[times.count / 2]))")
        print("BENCH duplicates: \(took), read \(p.count.read) bytes in \(w.reads.count) pieces, largest \(w.reads.map(\.count).max()!), room for contents \(DuplicateSearch.room), stopped after \(latency)")
    }
}

/// Made-up processes only.
@Suite struct ProcessUsageTests {
    func reading(_ pid: Int32, _ name: String? = "tool", started: UInt64 = 1, worked: Double?, rss: UInt64? = 1_000_000) -> ProcessReading {
        ProcessReading(id: ProcessIdentity(pid: pid, started: started), name: name, worked: worked.map { .seconds($0) }, rss: rss)
    }

    /// Processor time by the time that has really passed, never by the two seconds that were asked for.
    @Test(arguments: [
        (10.0, 12.0, 2.0, ProcessUsage.CPU.percent(100)), (10, 10.5, 2, .percent(25)), (10, 10, 2, .percent(0)),
        (10, 18, 2, .percent(400)), (10, 14, 8, .percent(50)),
        // Nothing to compare with, nothing said, a counter that went back, and a clock that stood still.
        (nil, 12, 2, .first), (10, nil, 2, .unavailable), (nil, nil, 2, .unavailable), (10, 9, 2, .unavailable), (10, 12, 0, .unavailable),
    ] as [(Double?, Double?, Double, ProcessUsage.CPU)])
    func processorTimeOfAnInterval(before: Double?, now: Double?, elapsed: Double, cpu: ProcessUsage.CPU) {
        let a = ProcessSnapshot(at: .seconds(100), readings: [reading(7, worked: before)]), b = ProcessSnapshot(at: .seconds(100 + elapsed), readings: [reading(7, worked: now)])
        #expect(b.usage(since: a).map(\.cpu) == [cpu])
    }

    @Test func aNumberThatPassesOnAndAProcessThatEnds() {
        let first = ProcessSnapshot(at: .zero, readings: [reading(7, "old", started: 1, worked: 50), reading(8, "gone", worked: 3), reading(9, "stays", worked: 1)])
        #expect(first.usage(since: nil).map(\.cpu) == [.first, .first, .first])
        // The new owner of number 7 has worked longer than the old one: only its start tells them apart.
        let next = ProcessSnapshot(at: .seconds(2), readings: [reading(7, "new", started: 2, worked: 60), reading(9, "stays", worked: 2)]).usage(since: first)
        #expect(next.map(\.name) == ["new", "stays"] && next.map(\.cpu) == [.first, .percent(50)])
    }

    @Test func searchAndOrder() {
        func line(_ pid: Int32, _ name: String?, _ cpu: ProcessUsage.CPU, _ rss: UInt64?) -> ProcessUsage { ProcessUsage(id: ProcessIdentity(pid: pid, started: 1), name: name, cpu: cpu, rss: rss) }
        let all = [line(1, "launchd", .unavailable, nil), line(2, "Safari", .percent(3), 900), line(3, "swift-build", .percent(310), 400), line(4, "fresh", .first, 2_000), line(6, "safari helper", .percent(3), 900), line(5, "Safari", .percent(3), 900), line(7, nil, .unavailable, 0)]
        func pids(_ list: [ProcessUsage]) -> [Int32] { list.map(\.id.pid) }
        // What is not known stands at the end and below a real zero; equal ones go by name and number.
        #expect(pids(ProcessOrder.cpu.sorted(all)) == [3, 2, 5, 6, 4, 1, 7] && pids(ProcessOrder.cpu.sorted(all.reversed())) == [3, 2, 5, 6, 4, 1, 7])
        #expect(pids(ProcessOrder.rss.sorted(all)) == [4, 2, 5, 6, 3, 7, 1])
        #expect(pids(ProcessUsage.search(all, "safari")) == [2, 6, 5] && ProcessUsage.search(all, "").count == 7 && ProcessUsage.search(all, "no such thing").isEmpty)
    }

    /// Bytes inside, a unit outside, and a word where there is no number.
    @Test func wordsOfALine() {
        let id = ProcessIdentity(pid: 1, started: 1)
        let known = ProcessUsage(id: id, name: "a", cpu: .percent(0), rss: 1_536_000_000), dark = ProcessUsage(id: id, name: nil, cpu: .unavailable, rss: nil)
        #expect(known.rss == 1_536_000_000 && known.rssText == Amount.size(1_536_000_000) && !known.isPartial && dark.isPartial)
        #expect(ProcessUsage.percent(1234.56, Locale(identifier: "en")) == "1234.6%" && ProcessUsage.percent(0, Locale(identifier: "en")) == "0.0%")
        guard AppLanguage.code == "en" else { return }
        #expect(known.rssText == "1.5 GB" && known.cpuText == "0.0%")
        #expect([dark.nameText, dark.cpuText, dark.rssText] == ["Name not available", "Not available", "Not available"] && ProcessUsage(id: id, name: "a", cpu: .first, rss: 0).cpuText == "Measuring…")
    }
}
