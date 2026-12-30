import Foundation
import os

/// Decimal, as Finder counts. Smaller things are added up by the scan but not kept.
public let smallest: UInt64 = 200_000_000

/// A measured file or folder and the parts of it that were worth keeping.
public final class Big: @unchecked Sendable {
    public let name: String
    public var bytes: UInt64 = 0
    /// What its removal would free, and what it holds together with files elsewhere.
    public var ties = Ties()
    /// Latest change of any file inside, seconds since 1970.
    public var newest: Int = 0
    public var dir = true
    /// A link that goes together with what it names; the walk itself never keeps links.
    var link = false
    public var marks: Marks = []
    public var dev: Int32 = 0
    public var ino: UInt64 = 0
    /// Of everything below, whatever was worth keeping.
    var finds = Finds()
    public var kids: [Big] = []
    /// Everything else that lies right here, when the walk takes notes: enough to say later what was not here.
    var small: [Small] = []
    /// There was more of it than was noted.
    var crowded = false
    struct Small: Sendable { var name: String, bytes: UInt64 }
    init(_ name: String) { self.name = name }
    subscript(_ kid: String) -> Big? { kids.first { $0.name == kid } }
    /// Everything exactly `depth` folders below, with its path from here.
    func below(_ depth: Int, _ rel: String = "") -> [(rel: String, big: Big)] {
        kids.flatMap { k in let path = rel.isEmpty ? k.name : "\(rel)/\(k.name)"; return depth == 1 ? [(path, k)] : k.below(depth - 1, path) }
    }
}

/// What a walk met on its way that no build makes: repositories, keys of programs, and places it could
/// not look into. Names only, like everything a walk knows.
public struct Finds: Sendable, Equatable {
    /// Folders with a `.git`, and repositories without a working copy.
    public var repos: [String] = []
    public var keys: [String] = []
    /// Something was not read, so there may be more.
    public var unread = false
    public init() {}

    mutating func merge(_ other: Finds) {
        if !other.repos.isEmpty { repos += other.repos }
        if !other.keys.isEmpty { keys += other.keys }
        if other.unread { unread = true }
    }

    /// "app-keypair.json": the key a program is published with. A build tool writes it once and never again the same.
    static func isKey(_ name: String) -> Bool { name.utf8.last.map { $0 | 0x20 } == 0x6e && name.utf8.count >= 13 && name.lowercased().hasSuffix("-keypair.json") }

    /// Looks again, right now. Blocks. What is no longer there holds nothing.
    public static func read(_ it: Item) -> Finds {
        var out = Finds()
        for path in it.parts.isEmpty ? [it.path] : it.parts.map(\.path) {
            var st = stat()
            if lstat(path, &st) != 0 { if errno != ENOENT { out.unread = true } }
            else if st.st_mode & S_IFMT == S_IFDIR {
                if let big = Walker(progress: Tally(), keep: .depth(0), ties: false).survey(path) { out.merge(big.finds) } else { out.unread = true }
            } else if isKey((path as NSString).lastPathComponent) { out.keys.append(path) }
        }
        return out
    }
}

/// A place whose contents, or some of them, the walk does not know, and why.
public struct Gap: Codable, Hashable, Sendable {
    public enum Why: String, Codable, Sendable {
        /// macOS let nobody in.
        case closed
        case failed
        /// Another disk is mounted there.
        case elsewhere
        /// The rules keep out of it.
        case hidden
    }
    public var path: String, why: Why
    /// It was meant to be read; otherwise it never was a part of the scan.
    public var isUnread: Bool { why == .closed || why == .failed }
}

/// What a walk has seen so far; also stops it.
public final class Tally: Sendable {
    public struct Count: Sendable { public var files = 0, bytes: UInt64 = 0, closed = 0; public init() {} }
    private struct State { var count = Count(); var stop = false; var links: Set<UInt64> = []; var gaps: Set<Gap> = [] }
    private let state = OSAllocatedUnfairLock(initialState: State())
    public init() {}
    public var count: Count { state.withLock { $0.count } }
    public var stopped: Bool { state.withLock { $0.stop } }
    public func stop() { state.withLock { $0.stop = true } }
    func add(files: Int, bytes: UInt64) { state.withLock { $0.count.files += files; $0.count.bytes += bytes } }
    /// Where it did not look, path by path.
    public var gaps: Set<Gap> { state.withLock { $0.gaps } }
    func add(gap path: String, _ why: Gap.Why) {
        state.withLock { s in
            s.gaps.insert(Gap(path: path, why: why))
            if why == .closed { s.count.closed += 1 }
        }
    }
    /// After a failed call. What has just gone is no gap: it is not there.
    func addGap(_ path: String, errno code: Int32) { if code != ENOENT { add(gap: path, code == EACCES || code == EPERM ? .closed : .failed) } }
    /// A file with several names takes its space once.
    func firstName(of ino: UInt64) -> Bool { state.withLock { $0.links.insert(ino).inserted } }
}

/// A parallel walk by `getattrlistbulk`. Reads names, sizes and dates; never opens a file, never
/// follows a link, never leaves the disk, never makes iCloud download anything.
public struct Walker: Sendable {
    /// `.big(n)` keeps every part of at least n bytes at any depth; `.depth(n)` keeps everything that
    /// lies up to n folders deep, whatever its size.
    public enum Keep: Sendable { case big(UInt64), depth(Int); public static let children = Keep.depth(1) }

    let progress: Tally
    let keep: Keep
    /// Asking what a file shares with its clones makes the walk two to four times slower: APFS looks
    /// it up file by file. Without it a clone counts as if its space were its own.
    let ties: Bool
    /// Also notes the names and sizes of what is not kept, in the folders that are.
    let notes: Bool
    public init(progress: Tally, keep: Keep, ties: Bool = true, notes: Bool = false) { self.progress = progress; self.keep = keep; self.ties = ties; self.notes = notes }

    /// Measured on 26 000 files: 4 threads take 0.16 s, 16 take 1.3 s waiting for each other in APFS.
    static let workers = 4
    /// The first levels are listed at once, everything below them is one job per folder.
    static let fan = 3
    /// More small things than this are not noted in one folder.
    static let most = 20_000

    final class Scratch { let bytes = UnsafeMutableRawBufferPointer.allocate(byteCount: 256 * 1024, alignment: 8); deinit { bytes.deallocate() } }

    /// `at` is the depth of the folder that holds the thing.
    private func kept(_ bytes: UInt64, at depth: Int) -> Bool {
        switch keep { case .big(let n): bytes >= n; case .depth(let n): depth < n }
    }

    private func add(_ kid: Big, to up: Big, at depth: Int) {
        up.bytes += kid.bytes
        up.ties.merge(kid.ties)
        up.newest = max(up.newest, kid.newest)
        up.finds.merge(kid.finds)
        if kept(kid.bytes, at: depth) { up.kids.append(kid) } else { kid.ties = Ties(); note(kid.name, kid.bytes, in: up) }
    }

    private func note(_ name: String, _ bytes: UInt64, in up: Big) {
        guard notes else { return }
        if up.small.count < Self.most { up.small.append(.init(name: name, bytes: bytes)) } else { up.crowded = true }
    }

    /// One folder: its own files added up, its subfolders by name.
    private func list(_ path: String, _ name: String, dev: Int32, at depth: Int, _ scratch: Scratch) -> (Big, [String])? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            progress.addGap(path, errno: errno)
            return nil
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { progress.addGap(path, errno: errno); return nil }
        guard dev == 0 || st.st_dev == dev else { progress.add(gap: path, .elsewhere); return nil }
        let big = Big(name)
        big.dev = st.st_dev
        big.ino = st.st_ino
        var dirs: [String] = []
        var files = 0
        // `HEAD`, `objects` and `refs` together are a repository of their own.
        var history: UInt8 = 0

        var want = Entry.wanted(ties: ties, bulk: true)
        let extended = ties ? Entry.extended : 0
        while true {
            let n = getattrlistbulk(fd, &want, scratch.bytes.baseAddress!, scratch.bytes.count, extended)
            if n < 0 {
                if errno == EINTR { continue }
                progress.addGap(path, errno: errno == ENOENT ? EIO : errno)
                big.finds.unread = true
                break
            }
            if n == 0 { break }
            var entry = UnsafeRawPointer(scratch.bytes.baseAddress!)
            for _ in 0..<n {
                defer { entry += Int(entry.loadUnaligned(as: UInt32.self)) }
                guard let e = Entry(entry) else { big.finds.unread = true; progress.add(gap: path, .failed); continue }
                big.marks.formUnion(.of(e.name))
                switch e.name {
                case "": big.finds.unread = true; progress.add(gap: path, .failed)
                case "HEAD": history |= 1
                case "objects": history |= 2
                case "refs": history |= 4
                default: break
                }
                if e.kind == 2 {
                    if !e.name.isEmpty { dirs.append(e.name) }
                    continue
                }
                let own = ties ? e.own(in: fd) ?? 0 : e.disk
                func tie(_ b: Big) { b.ties.add(disk: e.disk, own: own, cloneID: e.cloneID, clones: e.clones, ino: e.ino, links: e.links, dev: st.st_dev) }
                let disk = e.links > 1 && !progress.firstName(of: e.ino) ? 0 : e.disk
                let label = e.name
                files += 1
                let newest = e.kind == 1 && label != ".DS_Store" ? max(0, e.time) : 0
                big.bytes += disk
                tie(big)
                big.newest = max(big.newest, newest)
                let isKey = Finds.isKey(label)
                if isKey { big.finds.keys.append("\(path)/\(label)") }
                guard e.kind == 1, !label.isEmpty, kept(disk, at: depth) else {
                    // A link holds a place, but it is not the thing that may have stood there.
                    if e.kind != 5, !label.isEmpty { note(label, disk, in: big) }
                    continue
                }
                let kid = Big(label)
                kid.bytes = disk
                tie(kid)
                kid.dir = false
                kid.newest = newest
                kid.dev = st.st_dev
                kid.ino = e.ino
                if isKey { kid.finds.keys = ["\(path)/\(label)"] }
                big.kids.append(kid)
            }
        }
        if big.marks.contains(.git) || history == 7 && name != ".git" && !path.contains("/.git/") { big.finds.repos.append(path) }
        progress.add(files: files, bytes: big.bytes)
        return (big, dirs)
    }

    private func measure(_ path: String, _ name: String, dev: Int32, at depth: Int, _ scratch: Scratch) -> Big? {
        if progress.stopped { return nil }
        guard let (big, dirs) = list(path, name, dev: dev, at: depth, scratch) else { return nil }
        for d in dirs { if let kid = measure("\(path)/\(d)", d, dev: dev, at: depth + 1, scratch) { add(kid, to: big, at: depth) } else { big.finds.unread = true } }
        return big
    }

    /// Measures `root`; blocks, so call it off the main thread. `skip` cuts whole branches near the
    /// top by their path below `root`. Nil when the folder cannot be read or the walk was stopped.
    public func survey(_ root: String, skip: (String) -> Bool = { _ in false }) -> Big? {
        Self.keepCloudFilesAway()
        let scratch = Scratch()
        guard let (first, firstDirs) = list(root, (root as NSString).lastPathComponent, dev: 0, at: 0, scratch) else { return nil }
        struct Spot { let up: Int, path: String, depth: Int; var big: Big? }
        var spots = [Spot(up: 0, path: root, depth: 0, big: first)]
        var jobs: [Int] = []
        var todo: [(rel: String, name: String, up: Int, depth: Int)] = firstDirs.map { ($0, $0, 0, 1) }
        var at = 0
        while at < todo.count, !progress.stopped {
            let (rel, name, up, depth) = todo[at]
            at += 1
            let path = "\(root)/\(rel)"
            if skip(rel) { progress.add(gap: path, .hidden); continue }
            if depth >= Self.fan {
                jobs.append(spots.count)
                spots.append(Spot(up: up, path: path, depth: depth, big: nil))
            } else if let (big, dirs) = list(path, name, dev: first.dev, at: depth, scratch) {
                let me = spots.count
                spots.append(Spot(up: up, path: path, depth: depth, big: big))
                todo += dirs.map { ("\(rel)/\($0)", $0, me, depth + 1) }
            } else { spots[up].big!.finds.unread = true }
        }
        let work = jobs.map { (path: spots[$0].path, depth: spots[$0].depth) }
        let next = OSAllocatedUnfairLock(initialState: 0)
        let done = OSAllocatedUnfairLock(initialState: [Int: Big]())
        let group = DispatchGroup()
        let quality = Thread.current.qualityOfService == .utility ? QualityOfService.utility : .userInitiated
        for _ in 0..<min(Self.workers, work.count) {
            group.enter()
            let thread = Thread {
                Self.keepCloudFilesAway()
                let scratch = Scratch()
                while true {
                    let k = next.withLock { n in defer { n += 1 }; return n }
                    guard k < work.count else { break }
                    if let big = measure(work[k].path, (work[k].path as NSString).lastPathComponent, dev: first.dev, at: work[k].depth, scratch) { done.withLock { $0[k] = big } }
                }
                group.leave()
            }
            // Deep trees recurse deep; the default half a megabyte is not enough.
            thread.stackSize = 16 << 20
            thread.qualityOfService = quality
            thread.start()
        }
        group.wait()
        if progress.stopped { return nil }
        for (k, big) in done.withLock({ $0 }) { spots[jobs[k]].big = big }
        // A folder always stands after the one that holds it, so the sums fold from the end.
        for i in stride(from: spots.count - 1, to: 0, by: -1) {
            let up = spots[spots[i].up].big!
            if let big = spots[i].big { add(big, to: up, at: spots[i].depth - 1) } else { up.finds.unread = true }
        }
        return first
    }

    /// What the removal of one file or folder gives back. Blocks. Nil when it cannot be read or the
    /// walk was stopped.
    public static func ties(of path: String, progress: Tally) -> Ties? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        if st.st_mode & S_IFMT == S_IFDIR { return Walker(progress: progress, keep: .depth(0)).survey(path)?.ties }
        guard let e = entry(path) else { return nil }
        var out = Ties()
        out.add(disk: e.disk, own: e.own(in: AT_FDCWD, path) ?? 0, cloneID: e.cloneID, clones: e.clones, ino: e.ino, links: e.links, dev: st.st_dev)
        return out
    }

    /// The same for one name of a file, but nil as soon as the volume leaves anything unsaid: nothing is taken for zero
    /// or for the size of the file.
    static func exactTies(of path: String, _ file: FileState) -> Ties? {
        guard let e = entry(path), e.complete, e.ino == file.ino, let own = e.own(in: AT_FDCWD, path) else { return nil }
        var out = Ties()
        out.add(disk: e.disk, own: own, cloneID: e.cloneID, clones: e.clones, ino: e.ino, links: e.links, dev: file.dev)
        return out
    }

    private static func entry(_ path: String) -> Entry? {
        keepCloudFilesAway()
        let scratch = Scratch()
        var want = Entry.wanted(ties: true, bulk: false)
        guard getattrlistat(AT_FDCWD, path, &want, scratch.bytes.baseAddress!, scratch.bytes.count, UInt(Entry.extended | 1)) == 0 else { return nil }
        return Entry(UnsafeRawPointer(scratch.bytes.baseAddress!))
    }

    /// Reading a file or a folder that lives only in iCloud must not download it. For this thread only.
    static func keepCloudFilesAway() { _ = setiopolicy_np(3, 1, 1) }
}

/// What the system says about one file, in the order in which it packs the answer.
private struct Entry {
    var name = "", kind: UInt32 = 0, time = 0, ino: UInt64 = 0, links: UInt32 = 1, disk: UInt64 = 0
    var cloneID: UInt64 = 0, flags: UInt64 = 0, clones: UInt32 = 1
    /// The volume has answered everything that tells what the file shares.
    var complete = false

    private static let returned: UInt32 = 0x8000_0000, failed: UInt32 = 0x2000_0000
    private static let cName: UInt32 = 0x1, cType: UInt32 = 0x8, cTime: UInt32 = 0x400, cID: UInt32 = 0x0200_0000
    private static let fLinks: UInt32 = 0x1, fDisk: UInt32 = 0x4
    private static let xClone: UInt32 = 0x100, xFlags: UInt32 = 0x200, xClones: UInt32 = 0x1000
    static let extended: UInt64 = 0x20

    static func wanted(ties: Bool, bulk: Bool) -> attrlist {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.commonattr = returned | (bulk ? failed : 0) | cName | cType | cTime | cID
        want.fileattr = fLinks | fDisk
        want.forkattr = ties ? xClone | xFlags | xClones : 0
        return want
    }

    init?(_ entry: UnsafeRawPointer) {
        let common = entry.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        let file = entry.loadUnaligned(fromByteOffset: 16, as: UInt32.self)
        let more = entry.loadUnaligned(fromByteOffset: 20, as: UInt32.self)
        var at = entry + 24
        func take<T>(_: T.Type) -> T { defer { at += MemoryLayout<T>.size }; return at.loadUnaligned(as: T.self) }
        if common & Self.failed != 0, take(UInt32.self) != 0 { return nil }
        guard common & Self.cName != 0 else { return nil }
        let ref = at
        let offset = Int(take(Int32.self))
        _ = take(UInt32.self)
        // A name that is not UTF-8 cannot be shown or passed on, so it is only counted.
        name = String(validatingCString: (ref + offset).assumingMemoryBound(to: CChar.self)) ?? ""
        if common & Self.cType != 0 { kind = take(UInt32.self) }
        if common & Self.cTime != 0 { time = take(timespec.self).tv_sec }
        if common & Self.cID != 0 { ino = take(UInt64.self) }
        if file & Self.fLinks != 0 { links = take(UInt32.self) }
        if file & Self.fDisk != 0 { disk = UInt64(bitPattern: take(Int64.self)) }
        if more & Self.xClone != 0 { cloneID = take(UInt64.self) }
        if more & Self.xFlags != 0 { flags = take(UInt64.self) }
        if more & Self.xClones != 0 { clones = take(UInt32.self) }
        let forks = Self.xClone | Self.xFlags | Self.xClones
        complete = common & Self.cID != 0 && file & (Self.fLinks | Self.fDisk) == Self.fLinks | Self.fDisk && more & forks == forks
    }

    /// Bytes that no clone holds. Bit 0: may share blocks. Bit 6: shares all of them. Without either
    /// the size is its own, even when a snapshot of Time Machine still holds the blocks for a day.
    /// Nil when it could not be asked.
    func own(in folder: Int32, _ path: String? = nil) -> UInt64? {
        if flags & 0x41 == 0 { return disk }
        return flags & 0x40 != 0 && clones > 1 ? 0 : Self.privateSize(folder, path ?? name).map { min(disk, $0) }
    }

    private static func privateSize(_ folder: Int32, _ name: String) -> UInt64? {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.forkattr = 0x8
        var got = (UInt32(0), UInt32(0), UInt32(0), UInt32(0))
        guard getattrlistat(folder, name, &want, &got, 16, 0x21) == 0, got.0 >= 12 else { return nil }
        return UInt64(got.1) | UInt64(got.2) << 32
    }
}

/// Runs blocking disk work on a thread of its own.
public func offMain<T: Sendable>(_ quality: QualityOfService = .userInitiated, _ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { go in
        let t = Thread { go.resume(returning: work()) }
        t.stackSize = 16 << 20
        t.qualityOfService = quality
        t.start()
    }
}
