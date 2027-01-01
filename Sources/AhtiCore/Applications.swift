import BobukCore
import Foundation

/// How an app leaves this Mac.
public enum AppMethod: Sendable, Equatable {
    /// Homebrew has nothing to do with it: it goes to the Trash and can come back.
    case trash
    /// Exactly this cask owns exactly this app. Homebrew deletes it, and it does not come back.
    case homebrew(HomebrewInstall)
    /// Nobody can tell for sure, and why. Then Ahti removes nothing: neither way is a safe guess.
    case unknown(String)
    /// It lies where Ahti touches nothing.
    case refused(String)

    public var isKnown: Bool { switch self { case .trash, .homebrew: true; case .unknown, .refused: false } }
}

/// An app that may be offered for removal. The path is what it is: two copies with one name are two apps.
public struct InstalledApp: Identifiable, Sendable, Equatable {
    public enum Size: Sendable, Equatable { case asking, known(UInt64), unknown }

    public var path: String
    public var name: String
    public var version: String?
    /// What its own metadata says, for the question which files belong to it.
    public var bundle: InstalledApplication
    public var dev: Int32, ino: UInt64
    public var size = Size.asking
    /// Nil when that could not be found out.
    public var runs: Bool?
    /// Nil until it has been looked at.
    public var method: AppMethod?
    public var id: String { path }

    init(path: String, bundle: InstalledApplication, dev: Int32, ino: UInt64) {
        self.path = path; self.bundle = bundle; self.dev = dev; self.ino = ino
        name = String((path as NSString).lastPathComponent.dropLast(4))
        version = NSDictionary(contentsOfFile: "\(path)/Contents/Info.plist")?["CFBundleShortVersionString"] as? String
    }

    var identifier: String? { if case .identifier(let id) = bundle.identity { id } else { nil } }
    /// The same app in the same state, whatever has been learned about it since.
    func isSame(as other: InstalledApp) -> Bool { path == other.path && dev == other.dev && ino == other.ino && bundle.identity == other.bundle.identity }

    public var item: Item {
        var it = Item(name: name, path: path, what: L("App"), symbol: "app", after: L("You can install it again."), care: .app, bytes: size.bytes ?? 0)
        (it.dev, it.ino) = (dev, ino)
        return it
    }

    /// The apps whose name fits what was typed, in the order of the list. Nothing typed is every app.
    public static func search(_ apps: [InstalledApp], _ text: String) -> [InstalledApp] {
        let query = FuzzyQuery(text)
        return query.isEmpty ? apps : apps.filter { query.match($0.name) != nil }
    }
}

extension InstalledApp.Size {
    public var bytes: UInt64? { if case .known(let n) = self { n } else { nil } }
}

/// The order of the list. Equal ones stand by name and then by path, so the same apps always stand the same way.
public enum AppOrder: Sendable, CaseIterable {
    case name, size, folder

    public func sorted(_ apps: [InstalledApp]) -> [InstalledApp] {
        apps.sorted { a, b in
            switch self {
            case .name: break
            // The biggest first; an unknown size is not a small one, it stands at the end.
            case .size: if a.size.bytes != b.size.bytes { return (a.size.bytes.map(Double.init) ?? -1) > (b.size.bytes.map(Double.init) ?? -1) }
            case .folder:
                let (x, y) = ((a.path as NSString).deletingLastPathComponent, (b.path as NSString).deletingLastPathComponent)
                if x != y { return x < y }
            }
            let names = a.name.compare(b.name, options: [.caseInsensitive, .numeric, .diacriticInsensitive])
            return names == .orderedSame ? a.path < b.path : names == .orderedAscending
        }
    }
}

/// What was found in the person's Library beside an app.
public struct AppFiles: Sendable, Equatable {
    /// Chosen one by one, and never in advance.
    public enum Kind: Sendable, CaseIterable { case settings, caches, data }

    public struct File: Identifiable, Sendable, Equatable {
        public var item: Item
        public var kind: Kind
        public var size = InstalledApp.Size.asking
        public var id: String { item.path }
    }
    /// Looks related and is not offered, and why.
    public struct Kept: Sendable, Equatable { public var path: String, why: String }

    public var found: [File] = []
    public var kept: [Kept] = []
    public init(found: [File] = [], kept: [Kept] = []) { self.found = found; self.kept = kept }

    public func of(_ kind: Kind) -> [File] { found.filter { $0.kind == kind } }
}

/// Why nothing may move right now.
public enum AppDoubt: Error, Sendable, Equatable {
    /// The person closes it; Ahti never does.
    case runs
    case why(String)
}

/// What came out of an uninstall by Homebrew: what it said, and what the disk says.
public struct Uninstalled: Sendable, Equatable {
    public enum End: Sendable, Equatable { case done, failed(String), cancelled, timedOut }
    public var gone: Bool, end: End

    public func text(_ name: String) -> String {
        let what = switch (gone, end) {
        case (true, .done): L("Homebrew uninstalled “\(name)”. It is deleted and not in the Trash.")
        case (true, .failed(let said)): L("“\(name)” is deleted, but Homebrew reported an error. \(said)")
        case (true, .cancelled), (true, .timedOut): L("“\(name)” is deleted, though Homebrew was stopped before its end.")
        case (false, .done): L("Homebrew reported no error, but “\(name)” is still there.")
        case (false, .failed(let said)): L("Homebrew did not uninstall “\(name)”. \(said)")
        case (false, .cancelled): L("Stopped. “\(name)” is still there, but Homebrew may have done a part of its work.")
        case (false, .timedOut): L("Homebrew took too long and was stopped. “\(name)” is still there, but a part of the work may be done.")
        }
        // What Homebrew said may end without a full stop.
        return "\(what)\(what.hasSuffix(".") ? "" : ".") \(L("Ahti itself removed nothing."))"
    }
}

/// A program that runs: its file or its bundle, and the identifier when macOS tells it.
public struct Running: Sendable, Equatable {
    public var path: String, id: String?
    public init(path: String, id: String? = nil) { self.path = path; self.id = id }

    /// Every program of this Mac by its file, helpers inside apps too. Nil when macOS gives no list.
    public static func files() -> [Running]? {
        var pids = [pid_t](repeating: 0, count: 16_384)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard n > 0 else { return nil }
        var text = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(Int(n)).compactMap { pid in
            let length = pid > 0 ? Int(proc_pidpath(pid, &text, UInt32(text.count))) : 0
            return length > 0 ? Running(path: String(decoding: text.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self)) : nil
        }
    }
}

/// Reads the apps of this Mac and what is known about them. It changes nothing and blocks; `Remover` asks it again
/// right before every move.
public struct Applications: Sendable {
    public struct Listing: Sendable {
        public var apps: [InstalledApp] = []
        /// Folders with apps that could not be read.
        public var closed: [String] = []
        var inventory = ApplicationInventory(applications: [], isComplete: true)
    }

    let places: Places
    let running: @Sendable () -> [Running]?
    /// Where macOS knows apps with this identifier, on other disks too; nil when it gives no answer.
    let copies: @Sendable (String) -> [String]?
    /// More folders than this are not looked through for other copies.
    static let most = 20_000

    public init(places: Places, running: @escaping @Sendable () -> [Running]?, copies: @escaping @Sendable (String) -> [String]?) { self.places = places; self.running = running; self.copies = copies }

    // MARK: The list

    /// The apps of both applications folders and of the folders right in them. For the question whose a file is every app
    /// counts, also a deeper one, one of Apple's and Ahti itself.
    public func list() -> Listing {
        var out = walk()
        let programs = running()
        for i in out.apps.indices { out.apps[i].runs = runs(out.apps[i], programs) }
        return out
    }

    private func walk() -> Listing {
        var out = Listing(), seen: Set<String> = [], left = Self.most
        func look(_ folder: String, _ depth: Int, linked: Bool) {
            var st = stat()
            guard lstat(folder, &st) == 0 else {
                if errno != ENOENT { out.closed.append(folder) }
                return
            }
            // The apps behind a link are there, but nothing is removed through one.
            let linked = linked || st.st_mode & S_IFMT == S_IFLNK
            guard let real = real(folder), seen.insert(real).inserted else { return }
            left -= 1
            guard left > 0 else { out.inventory.isComplete = false; return }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { out.closed.append(folder); return }
            for name in names.sorted() {
                let path = "\(folder)/\(name)"
                guard lstat(path, &st) == 0 else {
                    if errno != ENOENT { out.inventory.isComplete = false }
                    continue
                }
                let link = st.st_mode & S_IFMT == S_IFLNK
                if link { guard stat(path, &st) == 0 else { continue } }
                guard st.st_mode & S_IFMT == S_IFDIR else { continue }
                guard name.lowercased().hasSuffix(".app") else {
                    // A link out of here leads to folders that are not for apps.
                    if !link, !Rules.isPackage(name.lowercased()) { look(path, depth + 1, linked: linked) }
                    continue
                }
                let bundle = InstalledApplication.read(URL(fileURLWithPath: path))
                out.inventory.applications.append(bundle)
                let app = InstalledApp(path: path, bundle: bundle, dev: st.st_dev, ino: st.st_ino)
                if depth < 2, !link, !linked, !name.hasPrefix("."), Rules.isOffered(name, identifier: app.identifier) { out.apps.append(app) }
            }
        }
        for root in [places.apps, "\(places.home)/Applications"] { look(root, 0, linked: false) }
        if !out.closed.isEmpty { out.inventory.isComplete = false }
        return out
    }

    /// The same app as it is now; nil when it is not there or not one to offer.
    private func again(_ app: InstalledApp) -> InstalledApp? {
        var st = stat()
        guard lstat(app.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
        let now = InstalledApp(path: app.path, bundle: .read(URL(fileURLWithPath: app.path)), dev: st.st_dev, ino: st.st_ino)
        return Rules.isOffered((app.path as NSString).lastPathComponent, identifier: now.identifier) ? now : nil
    }

    private func runs(_ app: InstalledApp, _ programs: [Running]?) -> Bool? {
        guard let programs else { return nil }
        let places = Set([app.path, real(app.path) ?? app.path]), id = app.identifier?.lowercased()
        return programs.contains { p in
            if places.contains(where: { p.path == $0 || p.path.hasPrefix($0 + "/") }) { return true }
            // macOS starts some downloaded apps from a made-up place, and then only the identifier tells. Another copy that
            // runs from a folder of its own is another app.
            return id != nil && p.id?.lowercased() == id && (p.path.isEmpty || p.path.contains("/AppTranslocation/") || isInTrash(p.path))
        }
    }

    // MARK: The way out

    /// How the app was installed, and so how it goes. Takes tenths of a second.
    public func method(of app: InstalledApp) -> AppMethod {
        let allowed = places.rel(app.path).map(Rules.mayRemove) ?? (app.path.hasPrefix(places.apps + "/") && Rules.mayRemoveShared(String(app.path.dropFirst(places.apps.count + 1))))
        guard allowed else { return .refused(L("Ahti does not touch this folder")) }
        if app.bundle.identity == .unreadable { return .unknown(L("Its description cannot be read, so it is not clear what this app is.")) }
        switch HomebrewDetection.owner(of: URL(fileURLWithPath: app.path), prefixes: places.brew) {
        case .confirmed(let install): return Tool.brew.names(install.cask.name) ? .homebrew(install) : .unknown(L("Strange name"))
        case .absent: return .trash
        case .ambiguous(let all): return .unknown(L("Several Homebrew installations claim it: \(all.map { "\($0.cask.name) (\($0.prefix.path))" }.joined(separator: ", "))."))
        case .unavailable(let problems): return .unknown(problems.first.map(Self.text) ?? L("There is no place to look for Homebrew."))
        }
    }

    private static func text(_ problem: HomebrewCheckProblem) -> String {
        switch problem {
        case .unreadable(let url): L("Ahti could not check whether Homebrew installed it: “\(url.path)” cannot be read.")
        case .noBrew(let install): L("Homebrew installed it as “\(install.cask.name)”, but brew is not at \(install.brew.path).")
        case .insideCaskItem(let cask, _): L("It is a part of what the Homebrew cask “\(cask)” installed.")
        case .namedByCask(let cask, _): L("The Homebrew cask “\(cask)” names this app, but keeps no link to it.")
        }
    }

    /// Nil when the size is not known for all of it. Blocks for as long as the walk takes.
    public func size(_ path: String, progress: Tally) -> UInt64? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        guard st.st_mode & S_IFMT == S_IFDIR else { return UInt64(max(0, st.st_blocks)) * 512 }
        guard let big = Walker(progress: progress, keep: .depth(0), ties: false).survey(path), !big.finds.unread else { return nil }
        return big.bytes
    }

    // MARK: Its files

    /// The files that surely belong to this app and to no other, and what only looks like it.
    public func files(of app: InstalledApp) -> AppFiles {
        var out = AppFiles()
        let got = owned(app)
        for file in got.owned {
            let path = file.url.path, kind: AppFiles.Kind = switch file.location {
            case .preferences, .savedState: .settings
            case .caches, .logs: .caches
            case .applicationSupport, .containers: .data
            }
            var st = stat()
            guard let rel = places.rel(path), Rules.mayRemoveWithApp(rel), lstat(path, &st) == 0 else { out.kept.append(.init(path: path, why: L("Ahti does not touch this folder"))); continue }
            var it = Item(name: (path as NSString).lastPathComponent, path: path, what: "", symbol: st.st_mode & S_IFMT == S_IFDIR ? "folder" : "doc", care: kind == .caches ? .regen : .own, bytes: 0)
            (it.dev, it.ino) = (st.st_dev, st.st_ino)
            out.found.append(.init(item: it, kind: kind))
        }
        out.kept += got.rejected.map { .init(path: $0.url.path, why: Self.text($0.reason)) } + got.unknown.map { .init(path: $0.url.path, why: Self.text($0.reason)) }
        return out
    }

    private func owned(_ app: InstalledApp) -> ApplicationFiles {
        var inventory = walk().inventory
        // A copy on another disk or deep in some folder uses the same files.
        let own = app.identifier.map { id in [id] + app.bundle.embeddedIdentifiers.filter { $0.lowercased().hasPrefix(id.lowercased() + ".") }.sorted() } ?? []
        for id in own {
            guard let paths = copies(id) else { inventory.isComplete = false; continue }
            for path in paths where !path.hasPrefix(app.path + "/") && !isInTrash(path) {
                var st = stat()
                // The app itself, where it lies after its move, is no other copy.
                guard stat(path, &st) == 0, st.st_ino != app.ino || st.st_dev != app.dev else { continue }
                inventory.applications.append(.read(URL(fileURLWithPath: path)))
            }
        }
        return ApplicationOwnership.files(of: app.bundle, inventory: inventory, home: URL(fileURLWithPath: places.home, isDirectory: true))
    }

    private static func text(_ reason: RejectedApplicationFile.Reason) -> String {
        switch reason {
        case .sharedWith(let apps): L("Also used by \(said(apps))")
        case .belongsTo(let apps): L("Belongs to \(said(apps))")
        case .sharedContainer: L("Several apps may share it")
        case .containerOf(let id): L("macOS says that it belongs to \(id)")
        case .symbolicLink: L("This is a link")
        }
    }
    private static func text(_ reason: UnknownApplicationFile.Reason) -> String {
        switch reason {
        case .noIdentifier: L("The app has no usable identifier, so nothing tells which files are its own")
        case .unreadable: L("Cannot be read, so it is not clear whose it is")
        case .similarIdentifier: L("The name is similar, but no app explains it")
        case .unverifiedInventory(let apps): apps.isEmpty ? L("Not all apps could be looked at, and another one may use it") : L("Another app may use it, and its description cannot be read: \(said(apps))")
        case .unexpectedKind: L("It is not what macOS keeps here")
        case .unidentifiedContainers(let n): L(n, "%@ container does not tell whose it is|%@ containers do not tell whose they are")
        }
    }
    private static func said(_ apps: [URL]) -> String { apps.map(\.path).joined(separator: ", ") }

    // MARK: Right before a move

    /// Why this app may not go now. Reads everything again: what it is, how it was installed, whether it runs.
    public func doubt(_ app: InstalledApp, expects method: AppMethod) -> AppDoubt? {
        guard let now = again(app) else { return .why(L("No longer there")) }
        guard now.isSame(as: app) else { return .why(L("This app has changed since the list was read")) }
        switch self.method(of: now) {
        case method where method.isKnown: break
        case .unknown(let why), .refused(let why): return .why(why)
        default: return .why(L("How this app was installed has changed. Look at it again."))
        }
        return still(now)
    }

    /// Why this file may not go now. Its app has already left.
    func doubt(_ file: AppFiles.File, of app: InstalledApp) -> AppDoubt? {
        var st = stat()
        guard lstat(app.path, &st) != 0 else { return .why(L("The app is there again")) }
        guard let now = files(of: app).found.first(where: { $0.id == file.id }) else { return .why(L("No longer surely a file of this app alone")) }
        guard now.item.dev == file.item.dev, now.item.ino == file.item.ino else { return .why(L("Changed since the disk was read")) }
        return still(app)
    }

    private func still(_ app: InstalledApp) -> AppDoubt? {
        switch runs(app, running()) {
        case true?: .runs
        case nil: .why(L("Ahti could not find out whether it is running"))
        case false?: nil
        }
    }

    private func isInTrash(_ path: String) -> Bool { path.contains("/.Trash/") || path.contains("/.Trashes/") }

    private func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
}
