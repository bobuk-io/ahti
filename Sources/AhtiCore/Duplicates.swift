import BobukCore
import CryptoKit
import Foundation
import os
import UniformTypeIdentifiers

/// What tells one state of a file from another.
struct FileState: Sendable, Equatable {
    var dev: Int32, ino: UInt64, kind: mode_t, links: UInt32, size: UInt64, blocks: UInt64
    var modified: Time, changed: Time, flags: UInt32
    struct Time: Sendable, Equatable, Comparable {
        var seconds: Int, nanos: Int
        init(_ t: timespec) { seconds = t.tv_sec; nanos = t.tv_nsec }
        static func < (a: Self, b: Self) -> Bool { (a.seconds, a.nanos) < (b.seconds, b.nanos) }
    }

    init(_ st: stat) {
        dev = st.st_dev; ino = st.st_ino; kind = st.st_mode & S_IFMT; links = UInt32(st.st_nlink)
        size = UInt64(max(0, st.st_size)); blocks = UInt64(max(0, st.st_blocks)) * 512
        modified = Time(st.st_mtimespec); changed = Time(st.st_ctimespec); flags = st.st_flags
    }

    /// Why this is no longer what `old` was. `strict` also sees a change that has put the old date back; the way to the
    /// Trash and back leaves such a trace too, so between a search and a move it says nothing.
    func differs(from old: FileState, strict: Bool) -> DuplicateSkip? {
        if dev != old.dev || ino != old.ino || kind != old.kind { return .replaced }
        return size != old.size || modified != old.modified || strict && changed != old.changed ? .changed : nil
    }
}

/// Why a file or a folder took no part in the search.
public enum DuplicateSkip: Int, Sendable, CaseIterable, Comparable {
    /// Smaller than the person asked for.
    case small
    /// Private, hidden, or none of Ahti's business.
    case hidden
    /// Builds, caches and packages: their programs make them again and need every copy.
    case rebuilt
    /// Programs, their data and the folders of agents.
    case program
    /// A folder that opens as one document.
    case package
    case link, elsewhere
    /// Its contents are not on this Mac, and reading would download them.
    case cloud
    case tracked, unanswered
    case changed, replaced, vanished, unreadable

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    init(errno code: Int32) {
        switch code { case ENOENT, ENOTDIR: self = .vanished; case ELOOP: self = .link; case EDEADLK: self = .cloud; default: self = .unreadable }
    }

    public func text(_ n: Int) -> String {
        switch self {
        case .small: L(n, "%@ file is smaller than the limit|%@ files are smaller than the limit")
        case .hidden: L(n, "%@ private or hidden place|%@ private or hidden places")
        case .rebuilt: L(n, "%@ build, cache or folder of packages|%@ builds, caches and folders of packages")
        case .program: L(n, "%@ place with programs or their data|%@ places with programs or their data")
        case .package: L(n, "%@ folder that opens as one document|%@ folders that open as one document")
        case .link: L(n, "%@ link, never followed|%@ links, never followed")
        case .elsewhere: L(n, "%@ folder on another disk|%@ folders on another disk")
        case .cloud: L(n, "%@ item is only in the cloud and was not downloaded|%@ items are only in the cloud and were not downloaded")
        case .tracked: L(n, "%@ file is kept by git|%@ files are kept by git")
        case .unanswered: L(n, "%@ file lies in a repository that git could not check|%@ files lie in repositories that git could not check")
        case .changed: L(n, "%@ file changed meanwhile|%@ files changed meanwhile")
        case .replaced: L(n, "%@ file was replaced by another one meanwhile|%@ files were replaced by others meanwhile")
        case .vanished: L(n, "%@ file or folder disappeared meanwhile|%@ files and folders disappeared meanwhile")
        case .unreadable: L(n, "%@ file or folder could not be read|%@ files and folders could not be read")
        }
    }

    /// Why it does not go to the Trash.
    var refusal: String {
        switch self {
        case .small, .hidden, .rebuilt, .program, .package, .elsewhere: L("Ahti does not touch this folder")
        case .link: L("The path leads through a link")
        case .cloud: L("Its contents are only in the cloud now")
        case .tracked: L("git keeps this file")
        case .unanswered: L("git could not check this")
        case .changed: L("Changed since the search")
        case .replaced: L("Another file stands in its place")
        case .vanished: L("No longer there")
        case .unreadable: L("Cannot be read")
        }
    }
}

/// What a removal gives back: an estimate of blocks, and of how many files nothing is known.
public struct Reclaim: Sendable, Equatable {
    public var bytes: UInt64 = 0
    public var unknown = 0
    public init(bytes: UInt64 = 0, unknown: Int = 0) { self.bytes = bytes; self.unknown = unknown }
    public var text: String {
        if unknown == 0 { return Words.frees(bytes) }
        return bytes == 0 ? L("not known") : L("at least \(Amount.size(bytes))")
    }
}

/// One file on the disk, whatever number of names it has in the searched folders.
public struct DuplicateFile: Sendable, Equatable, Identifiable {
    /// All its names here, sorted. They go to the Trash together: a name alone frees nothing.
    public let paths: [String]
    let state: FileState
    /// What it shares with other files; nil when the volume does not say.
    public internal(set) var ties: Ties?

    public var path: String { paths[0] }
    public var id: String { paths[0] }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public var bytes: UInt64 { state.size }
    public var modified: Date { Date(timeIntervalSince1970: Double(state.modified.seconds) + Double(state.modified.nanos) / 1e9) }
    /// It has names where the search does not look.
    public var hasOtherNames: Bool { state.links > UInt32(paths.count) }
    public var reclaim: Reclaim { Self.reclaim([self]) }

    func isSame(as other: DuplicateFile) -> Bool { state.dev == other.state.dev && state.ino == other.state.ino }

    /// What comes free when all of these are gone: blocks that two of them share count once, and those that anything else
    /// holds do not count.
    public static func reclaim(_ files: [DuplicateFile]) -> Reclaim {
        let ties = files.compactMap(\.ties)
        return Reclaim(bytes: ties.reduce(into: Ties()) { $0.merge($1) }.free, unknown: files.count - ties.count)
    }

    /// The most that comes free while one of them stays.
    static func potential(_ files: [DuplicateFile]) -> Reclaim {
        guard files.count > 1 else { return Reclaim() }
        let known = files.compactMap(\.ties)
        // One of those nobody knows about stays, so the rest is certain.
        if known.count < files.count { return Reclaim(bytes: known.reduce(into: Ties()) { $0.merge($1) }.free, unknown: files.count - known.count - 1) }
        // Everything but one of them, for each: what stands before it and what stands after it.
        var after = [Ties()]
        for t in known.dropFirst().reversed() { var sum = after[after.count - 1]; sum.merge(t); after.append(sum) }
        var before = Ties(), best: UInt64 = 0
        for t in known {
            var rest = before
            rest.merge(after.removeLast())
            best = max(best, rest.free)
            before.merge(t)
        }
        return Reclaim(bytes: best)
    }

    /// As `Remover` and the map know things.
    public var item: Item {
        var it = Item(name: name, path: path, what: L("File"), symbol: "doc", after: L("An equal file stays."), care: .own, bytes: state.blocks)
        if let ties { it.share(ties) } else { (it.frees, it.tied) = (0, false) }
        (it.dev, it.ino, it.newest) = (state.dev, state.ino, state.modified.seconds)
        if paths.count > 1 { it.parts = paths.map { Item.Part(path: $0, dev: state.dev, ino: state.ino) } }
        return it
    }
}

/// Files whose whole contents were compared and found equal.
public struct DuplicateGroup: Sendable, Equatable, Identifiable {
    public let id: String
    public var files: [DuplicateFile]
    public var potential: Reclaim
    init(_ files: [DuplicateFile]) {
        self.files = files.sorted { $0.path < $1.path }
        id = self.files[0].path
        potential = DuplicateFile.potential(files)
    }
}

/// How far a search or a last check is; also stops it.
public final class DuplicateProgress: Sendable {
    public enum Stage: Sendable, Equatable { case listing, git, sampling, comparing, measuring }
    public struct Count: Sendable, Equatable {
        public var stage = Stage.listing
        /// Files looked at by name and size.
        public var files = 0
        /// Files of this stage that are done, and all of them.
        public var checked = 0, total = 0
        /// Contents really read from files.
        public var read: UInt64 = 0
        public var skipped: [DuplicateSkip: Int] = [:]
        public init() {}
    }
    private struct State { var count = Count(); var stop = false }
    private let state = OSAllocatedUnfairLock(initialState: State())
    public init() {}
    public var count: Count { state.withLock { $0.count } }
    public var stopped: Bool { state.withLock { $0.stop } }
    public func stop() { state.withLock { $0.stop = true } }
    func enter(_ stage: Stage, of total: Int) { state.withLock { ($0.count.stage, $0.count.checked, $0.count.total) = (stage, 0, total) } }
    func add(files: Int) { state.withLock { $0.count.files += files } }
    func add(checked: Int) { state.withLock { $0.count.checked += checked } }
    func add(read: Int) { state.withLock { $0.count.read += UInt64(read) } }
    func skip(_ why: DuplicateSkip, _ n: Int = 1) { if n > 0 { state.withLock { $0.count.skipped[why, default: 0] += n } } }
}

public struct DuplicateResult: Sendable {
    /// The largest certain gain comes first.
    public var groups: [DuplicateGroup]
    public var count: DuplicateProgress.Count
}

/// Which places the search may look into. The rules decide; what is added here only takes away.
enum DuplicateGround {
    /// Names in a folder that say what it is.
    struct Signs {
        var marks: Marks = []
        /// `HEAD`, `objects` and `refs` together are a repository without a working copy.
        private var history: UInt8 = 0
        private var isCache = false
        static let names = [".git", "Cargo.toml", "Package.swift", "pyvenv.cfg", "package.json", "CACHEDIR.TAG", "HEAD", "objects", "refs"]
        mutating func see(_ name: String) {
            marks.formUnion(.of(name))
            switch name { case "CACHEDIR.TAG": isCache = true; case "HEAD": history |= 1; case "objects": history |= 2; case "refs": history |= 4; default: break }
        }
        var why: DuplicateSkip? { isCache ? .rebuilt : history == 7 ? .hidden : nil }
    }

    /// Why nothing in this folder is compared. Goes by names alone.
    static func folder(_ rel: String, beside: Marks, inside: Signs = Signs()) -> DuplicateSkip? {
        let name = (rel as NSString).lastPathComponent
        if Agent.of(rel) != nil || rel == "Applications" { return .program }
        if isPackage(name) { return .package }
        let r = Rules.home(rel, dir: true, beside: beside, inside: inside.marks)
        if r.build || r.care == .regen { return .rebuilt }
        if r.how == .hide || name.hasPrefix(".") { return .hidden }
        // A thing that is one whole, like a virtual machine or the programs of Go, and what no rule knows.
        if r.how == .unit || r.care != .own { return .program }
        // A `target` is a build only beside its project, and that was asked above.
        if name != "target", Shelf.of(rel) != nil || Rules.sealed(rel) != nil { return .program }
        return inside.why
    }

    /// The same for a file in a folder that may be looked into.
    static func file(_ rel: String) -> DuplicateSkip? {
        if (rel as NSString).lastPathComponent.hasPrefix(".") { return .hidden }
        let r = Rules.home(rel, dir: false)
        if rel.hasPrefix("Library/") { return r.how == .hide ? .hidden : r.care == .regen ? .rebuilt : .program }
        guard r.how != .hide, Rules.mayRemove(rel) else { return .hidden }
        return r.how == .open || r.care == .app || r.care == .unknown || Rules.sealed((rel as NSString).deletingLastPathComponent) != nil ? .program : nil
    }

    private static let kinds = OSAllocatedUnfairLock(initialState: [String: Bool]())

    /// By the rules, and by what macOS knows about names that end like this one.
    static func isPackage(_ name: String) -> Bool {
        if Rules.isPackage(name) || Rules.isPackage(name.lowercased()) { return true }
        let end = (name as NSString).pathExtension.lowercased()
        if end.isEmpty { return false }
        if let known = kinds.withLock({ $0[end] }) { return known }
        let got = [UTType.package, .bundle].contains { !UTType.types(tag: end, tagClass: .filenameExtension, conformingTo: $0).filter(\.isDeclared).isEmpty }
        kinds.withLock { $0[end] = got }
        return got
    }

    /// The person or a program has made this very folder a document.
    static func isPackage(_ folder: Int32) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        return fgetxattr(folder, "com.apple.FinderInfo", &info, 32, 0, 0) == 32 && info[8] & 0x20 != 0
    }
}

/// Looks for files with the same contents. It starts only when the person asks, reads on this Mac and keeps nothing.
///
/// Files of one size are told apart by short samples, and what is still alike is compared byte by byte to the end. A sample
/// or a fingerprint only ever proves that two files differ.
public struct DuplicateSearch: Sendable {
    /// Decimal, as Finder counts.
    public static let usual: UInt64 = 10_000_000
    static let chunk = 256 * 1024, width = 8, workers = 4, sample = 4096
    /// All the room that contents take in memory at one time.
    static let room = chunk * width * workers

    /// How contents are reached. The tests watch it and put things in the way.
    struct Disk: Sendable {
        var isAway: @Sendable (_ path: String, _ flags: UInt32) -> Bool = { $1 & UInt32(SF_DATALESS) != 0 }
        var open: @Sendable (_ path: String) -> Int32 = { Darwin.open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC) }
        var read: @Sendable (_ path: String, _ file: Int32, _ to: UnsafeMutableRawPointer, _ count: Int, _ at: off_t) -> Int = { Darwin.pread($1, $2, $3, $4) }
    }

    let places: Places
    let git: Git
    var disk = Disk()
    /// The home folder without links on the way: every path is opened from there, and any link after it is an error.
    private let home: String
    public init(places: Places, git: Git? = nil) {
        self.places = places
        self.git = git ?? Git(places: places)
        home = realpath(places.home, nil).map { p in defer { free(p) }; return String(cString: p) } ?? places.home
    }

    // MARK: The search

    /// Nil when it was stopped: what was not compared to the end is not told. Cancelling the task stops it too, and it comes
    /// back only when all its threads are done.
    public func run(least: UInt64 = usual, progress: DuplicateProgress = DuplicateProgress()) async -> DuplicateResult? {
        await withTaskCancellationHandler {
            let sizes = await offMain { list(least, progress) }
            if progress.stopped { return nil }
            let paths = sizes.flatMap { $0.flatMap(\.paths) }
            progress.enter(.git, of: paths.count)
            let kept = await git.kept(paths)
            if progress.stopped { return nil }
            return await offMain {
                let alike = compare(sizes.map { files in files.filter { may($0, kept, progress) } }, progress)
                guard let groups = alike.flatMap({ measure($0, progress) }), !progress.stopped else { return nil }
                return DuplicateResult(groups: groups, count: progress.count)
            }
        } onCancel: { progress.stop() }
    }

    private func may(_ f: DuplicateFile, _ kept: [String: Git.Kept], _ progress: DuplicateProgress) -> Bool {
        guard let why = Self.why(f, kept) else { return true }
        progress.skip(why)
        return false
    }
    private static func why(_ f: DuplicateFile, _ kept: [String: Git.Kept]) -> DuplicateSkip? {
        let said = f.paths.map { kept[$0] ?? .unknown }
        return said.contains(.tracked) ? .tracked : said.contains(.unknown) ? .unanswered : nil
    }

    /// Files that share their size with another one, by size. Reads names, sizes and dates; opens no file.
    private func list(_ least: UInt64, _ progress: DuplicateProgress) -> [[DuplicateFile]] {
        Walker.keepCloudFilesAway()
        struct Spot { var paths: [String], state: FileState }
        struct Identity: Hashable { var dev: Int32, ino: UInt64 }
        var sizes: [UInt64: [Spot]] = [:], links: [Identity: (size: UInt64, at: Int)] = [:], device: Int32?
        var next: [(rel: String, beside: Marks)] = [("", [])]
        while let (rel, beside) = next.popLast(), !progress.stopped {
            if !rel.isEmpty, let why = DuplicateGround.folder(rel, beside: beside) { progress.skip(why); continue }
            let fd = Darwin.open(home + "/" + rel, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { progress.skip(.init(errno: errno)); continue }
            guard let folder = fdopendir(fd) else { close(fd); progress.skip(.unreadable); continue }
            defer { closedir(folder) }
            var st = stat()
            guard fstat(fd, &st) == 0 else { progress.skip(.unreadable); continue }
            if device == nil { device = st.st_dev }
            if st.st_dev != device { progress.skip(.elsewhere); continue }
            if !rel.isEmpty, DuplicateGround.isPackage(fd) { progress.skip(.package); continue }
            var names: [(name: String, kind: UInt8)] = [], signs = DuplicateGround.Signs()
            errno = 0
            while let e = readdir(folder) {
                let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) { String(validatingCString: $0) } }
                guard let name else { progress.skip(.unreadable); continue }
                if name == "." || name == ".." { continue }
                signs.see(name)
                names.append((name, e.pointee.d_type))
            }
            if errno != 0 { progress.skip(.unreadable) }
            // Only now is it known what stands in it.
            if !rel.isEmpty, let why = DuplicateGround.folder(rel, beside: beside, inside: signs) { progress.skip(why); continue }
            var files = 0
            for (name, kind) in names {
                if progress.stopped { return [] }
                if kind == DT_LNK { progress.skip(.link); continue }
                guard kind == DT_REG || kind == DT_DIR || kind == DT_UNKNOWN else { continue }
                guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { progress.skip(.init(errno: errno)); continue }
                let path = rel.isEmpty ? name : "\(rel)/\(name)", state = FileState(st)
                if state.kind == S_IFLNK { progress.skip(.link); continue }
                if state.flags & UInt32(UF_HIDDEN) != 0 { progress.skip(.hidden); continue }
                if state.kind == S_IFDIR {
                    if disk.isAway(path, state.flags) { progress.skip(.cloud) } else { next.append((path, signs.marks)) }
                    continue
                }
                guard state.kind == S_IFREG else { continue }
                files += 1
                if name.hasPrefix(".") { progress.skip(.hidden); continue }
                if state.size < least { progress.skip(.small); continue }
                if disk.isAway(path, state.flags) { progress.skip(.cloud); continue }
                if state.links > 1 {
                    let one = Identity(dev: state.dev, ino: state.ino)
                    // Another name of a file that is here already.
                    if let known = links[one] { sizes[known.size]![known.at].paths.append(path); continue }
                    links[one] = (state.size, sizes[state.size]?.count ?? 0)
                }
                sizes[state.size, default: []].append(Spot(paths: [path], state: state))
            }
            progress.add(files: files)
        }
        return sizes.values.compactMap { spots in
            if spots.count < 2 { return nil }
            let files = spots.compactMap { s -> DuplicateFile? in
                if let why = s.paths.lazy.compactMap(DuplicateGround.file).first { progress.skip(why); return nil }
                return DuplicateFile(paths: s.paths.map { places.home + "/" + $0 }.sorted(), state: s.state)
            }
            return files.count < 2 ? nil : files.sorted { $0.path < $1.path }
        }
    }

    /// Groups with equal contents out of groups of equal size.
    private func compare(_ sizes: [[DuplicateFile]], _ progress: DuplicateProgress) -> [[DuplicateFile]]? {
        let sizes = sizes.filter { $0.count > 1 }
        // Files that are hardly longer than the samples are read whole at once.
        let short = sizes.filter { $0[0].bytes <= UInt64(16 * Self.sample) }, long = sizes.filter { $0[0].bytes > UInt64(16 * Self.sample) }.flatMap { $0 }
        progress.enter(.sampling, of: long.count)
        struct Look: Hashable { var size: UInt64, sample: SHA256.Digest }
        let looks = each(long, room: Self.sample) { f, buffer -> (Look, DuplicateFile)? in
            defer { progress.add(checked: 1) }
            let at = [0, f.bytes / 2, f.bytes - UInt64(Self.sample)].map { off_t($0) }
            return digest(f, buffer, at.map { ($0, Self.sample) }, progress).map { (Look(size: f.bytes, sample: $0), f) }
        }
        if progress.stopped { return nil }
        let alike = short + Dictionary(grouping: looks.compactMap { $0 }, by: \.0).values.map { $0.map(\.1) }.filter { $0.count > 1 }
        progress.enter(.comparing, of: alike.reduce(0) { $0 + $1.count })
        // The big ones first, so that no thread is left alone with them at the end.
        let found = each(alike.sorted { $0[0].bytes * UInt64($0.count) > $1[0].bytes * UInt64($1.count) }, room: Self.chunk * Self.width) { files, buffer in
            defer { progress.add(checked: files.count) }
            return equal(files, buffer, progress)
        }
        return progress.stopped ? nil : found.flatMap { $0 }
    }

    private func measure(_ groups: [[DuplicateFile]], _ progress: DuplicateProgress) -> [DuplicateGroup]? {
        progress.enter(.measuring, of: groups.reduce(0) { $0 + $1.count })
        let out = each(groups, room: 1) { files, _ in
            defer { progress.add(checked: files.count) }
            return DuplicateGroup(files.map { f in var f = f; f.ties = progress.stopped ? nil : ties(f); return f })
        }
        return progress.stopped ? nil : out.sorted { ($0.potential.bytes, $0.files[0].bytes, $1.id) > ($1.potential.bytes, $1.files[0].bytes, $0.id) }
    }

    func ties(_ f: DuplicateFile) -> Ties? {
        var out = Ties()
        for p in f.paths { if let one = Walker.exactTies(of: real(p), f.state) { out.merge(one) } else { return nil } }
        return out
    }

    /// The same work on many things: a few threads, each with one piece of memory. Comes back when all of them are done.
    private func each<T: Sendable, R: Sendable>(_ list: [T], room: Int, _ work: @escaping @Sendable (T, UnsafeMutableRawBufferPointer) -> R) -> [R] {
        let next = OSAllocatedUnfairLock(initialState: 0), done = OSAllocatedUnfairLock(initialState: [(Int, R)]()), group = DispatchGroup()
        for _ in 0..<min(Self.workers, list.count) {
            group.enter()
            Thread.detachNewThread {
                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: room, alignment: 16_384)
                while case let i = next.withLock({ n in defer { n += 1 }; return n }), i < list.count {
                    let got = work(list[i], buffer)
                    done.withLock { $0.append((i, got)) }
                }
                buffer.deallocate()
                group.leave()
            }
        }
        group.wait()
        return done.withLock { $0 }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    // MARK: Contents

    private func real(_ path: String) -> String { home + path.dropFirst(places.home.count) }

    /// Whether every name still leads to this file, without a link on the way.
    private func look(_ f: DuplicateFile, strict: Bool) -> DuplicateSkip? {
        for path in f.paths {
            var st = stat()
            guard fstatat(AT_FDCWD, real(path), &st, AT_SYMLINK_NOFOLLOW_ANY) == 0 else { return .init(errno: errno) }
            if let why = FileState(st).differs(from: f.state, strict: strict) { return why }
            if disk.isAway(String(path.dropFirst(places.home.count + 1)), st.st_flags) { return .cloud }
        }
        return nil
    }

    /// A file being read. What it was at the start it has to be at the end.
    private struct Reading { var file: DuplicateFile, fd: Int32, start: FileState }

    private func begin(_ f: DuplicateFile, strict: Bool) -> Result<Reading, Halt> {
        // For this very thread: whatever happens in between, a read must never download.
        Walker.keepCloudFilesAway()
        if let why = look(f, strict: strict) { return .failure(.init(why: why)) }
        let fd = disk.open(real(f.path))
        guard fd >= 0 else { return .failure(.init(why: .init(errno: errno))) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { close(fd); return .failure(.init(why: .unreadable)) }
        if let why = FileState(st).differs(from: f.state, strict: strict) { close(fd); return .failure(.init(why: why)) }
        // It is read again on the way to the Trash, and other programs need the memory more.
        if f.bytes > 1 << 20 { _ = fcntl(fd, F_NOCACHE, 1) }
        return .success(Reading(file: f, fd: fd, start: FileState(st)))
    }
    private struct Halt: Error { var why: DuplicateSkip }

    private func end(_ r: Reading) -> DuplicateSkip? {
        var st = stat()
        guard fstat(r.fd, &st) == 0 else { return .unreadable }
        // The path first: it knows whether the file has gone or only changed.
        return look(DuplicateFile(paths: r.file.paths, state: r.start), strict: true) ?? FileState(st).differs(from: r.start, strict: true)
    }

    /// Exactly `count` bytes, or why not; nil in `why` when it was stopped.
    private func fill(_ r: Reading, _ to: UnsafeMutableRawPointer, _ count: Int, _ at: off_t, _ progress: DuplicateProgress) -> (ok: Bool, why: DuplicateSkip?) {
        var got = 0
        while got < count {
            if progress.stopped { return (false, nil) }
            let n = disk.read(r.file.path, r.fd, to + got, count - got, at + off_t(got))
            if n < 0 { if errno == EINTR { continue }; return (false, .init(errno: errno)) }
            // Shorter than it was.
            if n == 0 { return (false, .changed) }
            got += n
            progress.add(read: n)
        }
        return (true, nil)
    }

    /// A fingerprint of some pieces of a file. It can only tell files apart.
    private func digest(_ f: DuplicateFile, _ buffer: UnsafeMutableRawBufferPointer, _ pieces: some Sequence<(off_t, Int)>, _ progress: DuplicateProgress) -> SHA256.Digest? {
        if progress.stopped { return nil }
        switch begin(f, strict: true) {
        case .failure(let halt): progress.skip(halt.why); return nil
        case .success(let r):
            defer { close(r.fd) }
            var sum = SHA256()
            for (at, count) in pieces {
                let got = fill(r, buffer.baseAddress!, count, at, progress)
                guard got.ok else { if let why = got.why { progress.skip(why) }; return nil }
                sum.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[0..<count]))
            }
            if let why = end(r) { progress.skip(why); return nil }
            return sum.finalize()
        }
    }

    private static func pieces(_ size: UInt64) -> [(off_t, Int)] { stride(from: 0, to: size, by: chunk).map { (off_t($0), Int(min(UInt64(chunk), size - $0))) } }

    /// The files among these that are equal to the last byte. All of them have one size.
    private func equal(_ files: [DuplicateFile], _ buffer: UnsafeMutableRawBufferPointer, _ progress: DuplicateProgress) -> [[DuplicateFile]] {
        func together(_ some: [DuplicateFile]) -> [[DuplicateFile]] {
            let got = sideBySide(some, buffer, strict: true, progress)
            for why in got.lost.values { progress.skip(why) }
            return got.classes
        }
        if files.count <= Self.width { return together(files).filter { $0.count > 1 } }
        // More than can be open at once: first each is read alone, so that many different files are not read again and again.
        var alike: [SHA256.Digest: [DuplicateFile]] = [:]
        for f in files { if let sum = digest(f, buffer, Self.pieces(f.bytes), progress) { alike[sum, default: []].append(f) } }
        var out: [[DuplicateFile]] = []
        for bucket in alike.values where bucket.count > 1 {
            var rest = bucket
            while rest.count > 1, !progress.stopped {
                var left = rest[...], one: [DuplicateFile] = []
                rest = []
                while !left.isEmpty, !progress.stopped {
                    // One of the group stands beside each next few.
                    let batch = one.prefix(1) + left.prefix(Self.width - min(1, one.count))
                    left = left.dropFirst(batch.count - min(1, one.count))
                    var got = together(Array(batch)).sorted { $0.count > $1.count }
                    if one.isEmpty { one = got.isEmpty ? [] : got.removeFirst() }
                    else if let i = got.firstIndex(where: { $0.contains { $0.id == one[0].id } }) { one += got.remove(at: i).filter { $0.id != one[0].id } }
                    // The one that stood beside them has changed.
                    else { one.removeFirst() }
                    rest += got.flatMap { $0 }
                }
                if one.count > 1 { out.append(one) }
            }
        }
        return out
    }

    /// Reads a few files in step and parts them at the first byte that differs. A file that is alone is read no further.
    private func sideBySide(_ files: [DuplicateFile], _ buffer: UnsafeMutableRawBufferPointer, strict: Bool, _ progress: DuplicateProgress) -> (classes: [[DuplicateFile]], lost: [Int: DuplicateSkip]) {
        var lost: [Int: DuplicateSkip] = [:], open: [Int: Reading] = [:]
        defer { for r in open.values { close(r.fd) } }
        for (i, f) in files.enumerated() {
            if progress.stopped { return ([], [:]) }
            switch begin(f, strict: strict) { case .success(let r): open[i] = r; case .failure(let halt): lost[i] = halt.why }
        }
        func room(_ i: Int) -> UnsafeMutableRawPointer { buffer.baseAddress! + i * Self.chunk }
        var classes = [open.keys.sorted()]
        for (at, count) in Self.pieces(files[0].bytes) {
            if !classes.contains(where: { $0.count > 1 }) { break }
            classes = classes.flatMap { one -> [[Int]] in
                if one.count < 2 { return [one] }
                var parts: [[Int]] = []
                for i in one {
                    let got = fill(open[i]!, room(i), count, at, progress)
                    guard got.ok else { lost[i] = got.why; continue }
                    if let k = parts.firstIndex(where: { memcmp(room($0[0]), room(i), count) == 0 }) { parts[k].append(i) } else { parts.append([i]) }
                }
                return parts
            }
            if progress.stopped { return ([], [:]) }
        }
        for i in classes.joined() { if let why = end(open[i]!) { lost[i] = why } }
        return (classes.map { $0.filter { lost[$0] == nil }.map { files[$0] } }.filter { !$0.isEmpty }, lost)
    }

    // MARK: The last check

    /// Why a file must not be read or moved as things stand now: its place, every folder on the way, itself.
    func refuse(_ f: DuplicateFile) -> DuplicateSkip? {
        Walker.keepCloudFilesAway()
        for path in f.paths {
            guard let rel = places.rel(path) else { return .elsewhere }
            var beside: Marks = [], up = ""
            for (n, step) in ([""] + (rel as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)).enumerated() {
                up = n < 2 ? step : "\(up)/\(step)"
                if n > 0, let why = DuplicateGround.folder(up, beside: beside) { return why }
                let fd = Darwin.open(home + "/" + up, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard fd >= 0 else { return .init(errno: errno) }
                defer { close(fd) }
                var st = stat(), signs = DuplicateGround.Signs()
                guard fstat(fd, &st) == 0 else { return .unreadable }
                if n > 0, st.st_flags & UInt32(UF_HIDDEN) != 0 { return .hidden }
                if n > 0, DuplicateGround.isPackage(fd) { return .package }
                for name in DuplicateGround.Signs.names {
                    if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 { signs.see(name) } else if errno != ENOENT { return .unreadable }
                }
                if n > 0, let why = DuplicateGround.folder(up, beside: beside, inside: signs) { return why }
                beside = signs.marks
            }
            if let why = DuplicateGround.file(rel) { return why }
            var st = stat()
            guard fstatat(AT_FDCWD, real(path), &st, AT_SYMLINK_NOFOLLOW_ANY) == 0 else { return .init(errno: errno) }
            if st.st_flags & UInt32(UF_HIDDEN) != 0 { return .hidden }
        }
        return look(f, strict: false)
    }

    /// Proves right now that `file` may go and that an equal one stays. Nil means yes. `culprit` is the file that did not
    /// pass, when nothing proves any more that it is equal to the others.
    func prove(_ file: DuplicateFile, keeping kept: [DuplicateFile], progress: DuplicateProgress) async -> Doubt? {
        // The same file under another name is no copy.
        let kept = kept.filter { !$0.isSame(as: file) }
        guard let stays = kept.first else { return Doubt(why: L("No other copy would stay"), culprit: nil) }
        let all = [file] + kept
        @Sendable func doubt(_ f: DuplicateFile, _ why: DuplicateSkip) -> Doubt {
            Doubt(why: f.id == file.id ? why.refusal : "\(L("The copy that stays, “\(f.name)”, did not pass the check")). \(why.refusal)", culprit: f.id)
        }
        func standing() async -> Doubt? { await offMain { for f in all { if let why = refuse(f) { return doubt(f, why) } }; return nil } }
        func tracked() async -> Doubt? {
            let said = await git.kept(all.flatMap(\.paths))
            for f in all { if let why = Self.why(f, said) { return doubt(f, why) } }
            return nil
        }
        // Nothing is read before its place is known to be allowed.
        if let no = await standing() { return no }
        if let no = await tracked() { return no }
        let read = await offMain { () -> Doubt? in
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 2 * Self.chunk, alignment: 16_384)
            defer { buffer.deallocate() }
            let got = sideBySide([stays, file], buffer, strict: false, progress)
            if progress.stopped { return Doubt(why: "", culprit: nil, isStop: true) }
            if let why = got.lost[0] { return doubt(stays, why) }
            if let why = got.lost[1] { return doubt(file, why) }
            return got.classes.count == 1 ? nil : Doubt(why: L("The contents are no longer the same"), culprit: file.id)
        }
        if let read { return read }
        // A long file takes a while, and much can happen meanwhile.
        if let no = await tracked() { return no }
        return await standing()
    }

    public struct Doubt: Sendable, Equatable { public internal(set) var why: String, culprit: String?; var isStop = false }
}

/// What the person has chosen among the groups. In every group something stays.
public struct DuplicateChoice: Sendable {
    public enum Keep: Sendable, Equatable { case oldest, newest, folder(String) }
    /// What is on the screen: groups of which more than one file is still there.
    public private(set) var groups: [DuplicateGroup]
    public private(set) var marked: Set<DuplicateFile.ID> = []
    /// Files that are no longer proven to be equal to the others, and why. They neither go nor count as what stays.
    public private(set) var doubts: [DuplicateFile.ID: String] = [:]
    /// Why the last removal left a file where it was.
    public private(set) var refusals: [DuplicateFile.ID: String] = [:]
    private var gone: Set<DuplicateFile.ID> = []
    private let whole: [DuplicateGroup]
    private var now: [DuplicateGroup]
    private let home: [DuplicateFile.ID: Int]

    public init(_ groups: [DuplicateGroup] = []) {
        self.groups = groups; whole = groups; now = groups
        home = Dictionary(groups.enumerated().flatMap { n, g in g.files.map { ($0.id, n) } }) { a, _ in a }
    }

    private func able(_ g: DuplicateGroup) -> [DuplicateFile] { g.files.filter { doubts[$0.id] == nil } }
    public func staying(in g: DuplicateGroup) -> [DuplicateFile] { able(g).filter { !marked.contains($0.id) } }
    /// Whether a click may change the mark: the last file that stays keeps staying.
    public func mayToggle(_ id: DuplicateFile.ID) -> Bool {
        guard let n = home[id], doubts[id] == nil, !gone.contains(id) else { return false }
        return marked.contains(id) || staying(in: now[n]).count > 1
    }
    @discardableResult public mutating func toggle(_ id: DuplicateFile.ID) -> Bool {
        guard mayToggle(id) else { return false }
        if marked.remove(id) == nil { marked.insert(id) }
        return true
    }
    public mutating func clear(in id: DuplicateGroup.ID? = nil) { for g in groups where id == nil || g.id == id { marked.subtract(g.files.map(\.id)) } }

    /// Marks everything but what the rule keeps, in one group or in all. Returns how many groups it left as they were,
    /// because none of their files lies in the folder.
    @discardableResult public mutating func keep(_ rule: Keep, in id: DuplicateGroup.ID? = nil) -> Int {
        var untouched = 0
        for g in groups where id == nil || g.id == id {
            let files = able(g)
            guard files.count > 1 else { continue }
            let stay: Set<DuplicateFile.ID>
            switch rule {
            // Files of one and the same time: the first path, so that the answer is always the same one.
            case .oldest: stay = [files.min { ($0.state.modified, $0.path) < ($1.state.modified, $1.path) }!.id]
            case .newest: stay = [files.min { $0.state.modified == $1.state.modified ? $0.path < $1.path : $0.state.modified > $1.state.modified }!.id]
            case .folder(let folder): stay = Set(files.filter { $0.paths.contains { $0.hasPrefix(folder == "/" ? folder : folder + "/") } }.map(\.id))
            }
            if stay.isEmpty { untouched += 1; continue }
            for f in files { if stay.contains(f.id) { marked.remove(f.id) } else { marked.insert(f.id) } }
        }
        return untouched
    }

    public var selected: [DuplicateFile] { marked.isEmpty ? [] : groups.flatMap { $0.files.filter { marked.contains($0.id) } } }
    /// Each file that goes, with those of its group that stay.
    public var jobs: [(file: DuplicateFile, keeping: [DuplicateFile])] {
        groups.flatMap { g in let stay = staying(in: g); return stay.isEmpty ? [] : g.files.filter { marked.contains($0.id) }.map { ($0, stay) } }
    }

    public mutating func moved(_ id: DuplicateFile.ID) { marked.remove(id); refusals[id] = nil; gone.insert(id); renew(id) }
    public mutating func back(_ id: DuplicateFile.ID) { if gone.remove(id) != nil { renew(id) } }
    public mutating func refused(_ id: DuplicateFile.ID, _ doubt: DuplicateSearch.Doubt) {
        marked.remove(id)
        refusals[id] = doubt.why
        guard let bad = doubt.culprit, home[bad] != nil else { return }
        marked.remove(bad)
        doubts[bad] = doubt.why
        renew(bad)
    }
    public mutating func forgetRefusals() { refusals = [:] }

    private mutating func renew(_ id: DuplicateFile.ID) {
        guard let n = home[id] else { return }
        now[n].files = whole[n].files.filter { !gone.contains($0.id) }
        now[n].potential = DuplicateFile.potential(able(now[n]))
        groups = now.filter { $0.files.count > 1 }
    }
}
