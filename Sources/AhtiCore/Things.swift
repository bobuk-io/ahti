import BobukCore
import CoreServices
import Foundation

/// How the time of last use is known.
public enum Trace: Sendable { case opened, changed, never, unknown }

/// One thing on the map.
public struct Item: Identifiable, Sendable, Equatable {
    public var name: String
    public var path: String
    public var what: String
    public var symbol: String
    public var after: String
    public var care: Care
    public var quiet = false
    public var bytes: UInt64
    /// What its removal gives back. Less than `bytes` when files elsewhere are clones of its files.
    public var frees: UInt64
    public var ties = Ties()
    /// The clones have been asked about; until then `frees` is only the most it can be.
    public var tied = true
    /// Days since the last use as far as it is known.
    public var idle = 0
    public var by = Trace.changed
    public var newest = 0
    public var dev: Int32 = 0
    public var ino: UInt64 = 0
    /// A plain folder, not a file or a package that opens as one document: one can look inside.
    public var folder = false
    /// The kind was named by Jev or a chat agent, not by the rules.
    public var jev = false
    /// What the program that owns the folder calls it; then only that program removes it.
    public var order: String?
    /// The files and folders it is made of, when it is more than `path`.
    public var parts: [Part] = []
    public struct Part: Sendable, Equatable { public var path: String, dev: Int32, ino: UInt64; var link = false }
    /// The folder on whose map it stands, when that is not the one that holds it.
    public var shownIn: String?
    /// Cannot be removed as a whole, only opened.
    public var fixed = false
    /// A build or the packages of a project. It lies among a person's files and may hold some of them, so
    /// `Git.check` has to pass it before the app marks it.
    public var build = false
    /// What the walk met in it.
    public var finds = Finds()
    /// One can look inside: a folder, or a package that a keeper knows.
    public var opens = false
    /// `path` is the thing itself and not the store that holds it.
    public var placed = true

    public var id: String { order.map { "\(path)#\($0)" } ?? path }

    public init(name: String, path: String, what: String = "", symbol: String = "folder", after: String = "", care: Care, bytes: UInt64) {
        self.name = name; self.path = path; self.what = what; self.symbol = symbol; self.after = after; self.care = care; self.bytes = bytes; self.frees = bytes
    }

    init(_ b: Big, path: String, rule r: Rule, now: Int) {
        self.init(name: Rules.title(path), path: path, what: r.what, symbol: r.symbol, after: r.after, care: r.care, bytes: b.bytes)
        share(b.ties)
        quiet = r.quiet
        build = r.build
        finds = b.finds
        idle = days(now, b.newest)
        newest = b.newest
        dev = b.dev
        ino = b.ino
        folder = b.dir && !Rules.isPackage(b.name)
        opens = folder || Shelf.isVideoLibrary(b.name)
    }

    public mutating func share(_ t: Ties) { ties = t; frees = min(bytes, t.free); tied = true }

    /// Worth telling: a noticeable part of it is held by clones elsewhere.
    public var shares: Bool { Double(frees) < Double(bytes) * 0.9 }

    /// What removing all of them gives back: clones that lie in two of them count once.
    public static func frees(_ items: [Item]) -> UInt64 {
        let tied = items.filter { !$0.ties.open.isEmpty }
        if tied.count < 2 { return items.reduce(0) { $0 + $1.frees } }
        let together = tied.sorted { $0.ties.open.count > $1.ties.open.count }.reduce(into: Ties()) { $0.merge($1.ties) }
        return min(items.reduce(0) { $0 + $1.bytes }, items.reduce(together.free) { $0 + ($1.ties.open.isEmpty ? $1.frees : 0) })
    }

    /// Used within this many days: a running program may still hold it.
    static let inUse = 7

    /// Marked without being asked: it comes back by itself or is a program, and its age is a fact.
    public var safe: Bool {
        // What gives nearly nothing back is not worth removing.
        guard !jev, !fixed, idle >= Self.inUse, Double(frees) >= Double(bytes) * 0.05 else { return false }
        switch care {
        case .regen: return !quiet
        case .app: return by == .opened
        case .own, .unknown: return false
        }
    }

    /// A program's own files are as old as its build, so their dates say nothing: it counts from the
    /// last launch, or from the day it was installed.
    mutating func date(used: Int?, added: Int?, now: Int) {
        if care == .app {
            by = used == nil ? .never : .opened
            idle = days(now, used ?? added ?? newest)
        } else if !folder, let used, used >= newest {
            // For a plain folder Spotlight answers with the day the folder itself changed: no use.
            idle = days(now, used)
            by = .opened
        }
    }

    public mutating func askSpotlight(now: Int) {
        guard care == .app || !folder, let md = MDItemCreateWithURL(nil, URL(fileURLWithPath: path) as CFURL) else {
            return date(used: nil, added: nil, now: now)
        }
        func at(_ key: CFString) -> Int? { (MDItemCopyAttribute(md, key) as? Date).map { Int($0.timeIntervalSince1970) } }
        date(used: at(kMDItemLastUsedDate), added: at("kMDItemDateAdded" as CFString), now: now)
    }
}

extension Item {
    /// Backups of devices lie in folders named by numbers; the name of the device is in their list.
    mutating func nameBackup(now: Int) {
        guard path.contains("/MobileSync/Backup/") else { return }
        let info = NSDictionary(contentsOfFile: "\(path)/Info.plist")
        name = (info?["Device Name"] as? String).map { L("Backup of \($0)") } ?? L("Device backup")
        if let made = info?["Last Backup Date"] as? Date { idle = days(now, Int(made.timeIntervalSince1970)) }
    }
}

/// The app that a folder was made for.
public enum Owner: Sendable, Equatable {
    /// Nothing reliable says whose it is: a name alone is only a guess.
    case unclear
    case app(String)
    /// The same, and the app is neither on this Mac nor running.
    case removed(String)

    static let note = ".com.apple.containermanagerd.metadata.plist"

    /// What macOS has written into the container that holds `path`. Blocks for one small file.
    public static func read(_ path: String, _ places: Places) -> Owner {
        // Several apps may share a group container, and nothing in it says which.
        guard let folder = Rules.container(path), let rel = places.rel(folder), !rel.hasPrefix("Library/Group Containers/") else { return .unclear }
        let fd = open("\(folder)/\(note)", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .unclear }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= 1 << 20, let data = try? file.read(upToCount: 1 << 20) else { return .unclear }
        return Rules.owner(data, folder: (folder as NSString).lastPathComponent)
    }

    /// Asks the Mac about the app. `named`: it has a name there; `installed`: nil when that could not be found out;
    /// `runs`: any of them runs. Only when every answer is no has the app been removed.
    public func checked(named: (String) -> Bool, installed: (String) -> Bool?, runs: ([String]) -> Bool) -> Owner {
        guard case .app(let id) = self else { return self }
        // "com.foo.app.share" is a part of "com.foo.app".
        let parts = id.split(separator: "."), ids = (2...parts.count).reversed().map { parts.prefix($0).joined(separator: ".") }
        return ids.allSatisfy { !named($0) && installed($0) == false } && !runs(ids) ? .removed(id) : self
    }
}

func days(_ now: Int, _ then: Int) -> Int { max(0, now - then) / 86_400 }

/// Turns measured folders into things that never overlap: no thing lies inside another, so the sum
/// is honest and no removal takes a neighbour with it.
struct Picking {
    let root: String
    let now: Int
    var out: [Item] = []
    /// A folder in use younger than this is opened up in search of old things inside.
    static let fresh = 30

    init(root: String, now: Int) { self.root = root; self.now = now }

    private func below(_ rel: String, _ name: String) -> String { rel.isEmpty ? name : "\(rel)/\(name)" }

    /// Adds the things found in `b` and returns their bytes.
    @discardableResult
    mutating func pick(_ b: Big, _ rel: String = "", beside: Marks = []) -> UInt64 {
        let r = Rules.home(rel, dir: b.dir, beside: beside, inside: b.marks)
        let path = rel.isEmpty ? root : "\(root)/\(rel)"
        switch r.how {
        case .hide: return 0
        case .unit: out.append(Item(b, path: path, rule: r, now: now)); return b.bytes
        case .open: return inner(b, rel)
        case .dig:
            let mark = out.count
            let fresh = r.care == .own && days(now, b.newest) < Self.fresh && !b.marks.contains(.git)
            let got = fresh ? inner(b, rel) : parts(b, rel)
            if fresh ? got > 0 : got * 2 >= b.bytes { return got }
            out.removeSubrange(mark...)
            out.append(Item(b, path: path, rule: r, now: now))
            return b.bytes
        }
    }

    private mutating func inner(_ b: Big, _ rel: String) -> UInt64 {
        b.kids.reduce(0) { $0 + pick($1, below(rel, $1.name), beside: b.marks) }
    }

    /// Only the recreatable parts inside `b`.
    private mutating func parts(_ b: Big, _ rel: String) -> UInt64 {
        var got: UInt64 = 0
        for kid in b.kids where kid.dir {
            let path = below(rel, kid.name)
            let r = Rules.home(path, dir: true, beside: b.marks, inside: kid.marks)
            if r.how == .unit, r.care == .regen {
                out.append(Item(kid, path: "\(root)/\(path)", rule: r, now: now))
                got += kid.bytes
            } else if r.how == .open || r.how == .dig {
                got += parts(kid, path)
            }
        }
        return got
    }

    /// Everything in /Applications.
    mutating func pickApps(_ b: Big, _ shared: String) {
        for kid in b.kids {
            var r = Rules.application(kid.name, top: false)
            if r.how == .hide || (r.how == .open && !kid.dir) { continue }
            // Suites keep their programs in a folder of their own.
            if r.how == .open { r = Rule(how: .unit, care: .app, what: L("Folder of apps"), after: L("You can install them again."), symbol: "app") }
            out.append(Item(kid, path: "\(shared)/\(kid.name)", rule: r, now: now))
        }
    }
}

/// Where the program works. `AHTI_HOME`, `AHTI_APPS` and `AHTI_BREW` point it at another tree, for tests and demos.
public struct Places: Sendable {
    public var home: String
    public var apps: String
    /// Asks Xcode about the systems of its simulators; nil when there is no Xcode or in tests.
    public var xcrun: String?
    /// The program git; nil when the Mac has none, or in tests that do not need it.
    public var git: String?
    /// Docker and how it is reached; nil in tests that do not need it.
    public var docker: Docker?
    /// Where Homebrew may be. With no place to look nothing tells how an app was installed.
    public var brew: [URL]
    public init(home: String, apps: String, xcrun: String? = nil, git: String? = nil, docker: Docker? = nil, brew: [URL] = []) { self.home = home; self.apps = apps; self.xcrun = xcrun; self.git = git; self.docker = docker; self.brew = brew }
    public static let current: Places = {
        let env = ProcessInfo.processInfo.environment
        // Without Xcode, xcrun would ask the person to install it.
        let xcode = ["/Applications/Xcode.app", "/var/db/xcode_select_link"].contains { FileManager.default.fileExists(atPath: $0) }
        let git = (["/opt/homebrew/bin/git", "/usr/local/bin/git"] + (xcode || FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools") ? ["/usr/bin/git"] : [])).first { FileManager.default.isExecutableFile(atPath: $0) }
        let home = env["AHTI_HOME"] ?? NSHomeDirectory()
        return Places(home: home, apps: env["AHTI_APPS"] ?? "/Applications",
                      xcrun: env["AHTI_HOME"] == nil && xcode ? "/usr/bin/xcrun" : env["AHTI_XCRUN"], git: git, docker: .here(home),
                      brew: env["AHTI_HOME"] == nil ? HomebrewDetection.prefixes(environment: env) : [URL(fileURLWithPath: env["AHTI_BREW"] ?? "\(home)/homebrew")])
    }()
    /// The path below the home folder, or nil for anything outside it.
    public func rel(_ path: String) -> String? { path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : nil }
    /// As people read it: "~/Library/…" for what lies in the home folder.
    public func short(_ path: String) -> String { AppPaths.abbreviated(path, home: home) }

    /// Where Ahti keeps what it has seen in earlier scans.
    public var history: URL { AppPaths(supportFolder: "Ahti", home: URL(fileURLWithPath: home, isDirectory: true)).file("history") }

    public var free: UInt64 {
        let v = try? URL(fileURLWithPath: home).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return UInt64(max(0, v?.volumeAvailableCapacityForImportantUsage ?? 0))
    }
}

/// A finished reading of the disk: the things for the map, and all that was seen on the way to them.
public struct Scan: Sendable {
    public var items: [Item]
    let date: Date
    /// Nil when the folder could not be read; `gaps` says why.
    let home: Big?, apps: Big?
    let gaps: Set<Gap>
}

/// The big things of the whole Mac, as fast as the disk can tell. Blocks. What is slow to learn comes
/// after: `Item.askSpotlight`, `systems` and `Walker.ties`.
public func scan(_ places: Places, progress: Tally, now date: Date = .now) -> Scan {
    let now = Int(date.timeIntervalSince1970)
    var picking = Picking(root: places.home, now: now)
    let walker = Walker(progress: progress, keep: .big(smallest), ties: false, notes: true)
    // What an agent's folder hides is still a part of its size.
    let home = walker.survey(places.home, skip: { Agent.of($0) == nil && Rules.home($0, dir: true).how == .hide })
    if let home { picking.pick(home) }
    let apps = walker.survey(places.apps)
    if let apps { picking.pickApps(apps, places.apps) }
    let items = picking.out.filter { $0.bytes >= smallest }.map { var it = $0; it.tied = false; it.nameBackup(now: now); return it }.sorted { $0.bytes > $1.bytes }
    return Scan(items: items, date: date, home: home, apps: apps, gaps: progress.gaps)
}

/// The systems of the simulators, as Xcode knows them. Blocks.
public func systems(_ places: Places, now: Date = .now) -> Item? {
    Runtimes.item(places, now: Int(now.timeIntervalSince1970)).flatMap { $0.bytes >= smallest ? $0 : nil }
}
