import BobukCore
import Foundation

/// One finished scan, as it is kept to compare later ones with it: names, sizes on the disk and where it could not
/// look. What stood small beside the big things is in it too, or nobody could tell later what is new and what has grown.
public struct Snapshot: Codable, Sendable, Equatable {
    static let format = 1
    var format = Snapshot.format
    /// Milliseconds since 1970.
    var at: Int
    /// From this size on a thing stood on the map.
    var least: UInt64
    var roots: [Root]
    var gaps: [Gap]
    /// Things of earlier scans that were looked for by path and are not there.
    var gone: [String] = []

    struct Root: Codable, Sendable, Equatable { var path: String; var spot: Spot? }
    /// A file or a folder. The short keys keep thousands of them small.
    struct Spot: Codable, Sendable, Equatable {
        var name: String
        var bytes: UInt64
        /// All that lies in it; nil when nobody wrote that down.
        var kids: [Spot]?
        /// There was more in it than was written down.
        var crowded: Bool?
        /// It stood on the map as one thing.
        var thing: Bool?
        /// The rules never show it.
        var hidden: Bool?
        /// What it holds together with names elsewhere: the same files may count here or there.
        var elsewhere: UInt64?
        enum CodingKeys: String, CodingKey { case name = "n", bytes = "b", kids = "k", crowded = "c", thing = "t", hidden = "h", elsewhere = "e" }
    }

    /// The tests prepare theirs.
    init(at: Int, least: UInt64 = smallest, roots: [Root], gaps: [Gap] = []) { self.at = at; self.least = least; self.roots = roots; self.gaps = gaps }

    public var date: Date { Date(timeIntervalSince1970: Double(at) / 1000) }

    /// Nil when the home folder could not be read at all: nothing can be compared with that.
    public init?(_ scan: Scan, _ places: Places) {
        guard let home = scan.home else { return nil }
        let things = Set(scan.items.map(\.path))
        func spot(_ b: Big, _ path: String) -> Spot {
            var s = Spot(name: b.name, bytes: b.bytes)
            if case let n = b.ties.elsewhere, n > 0 { s.elsewhere = n }
            if things.contains(path) { s.thing = true }
            return s
        }
        func small(_ b: Big) -> [Spot] { b.small.map { Spot(name: $0.name, bytes: $0.bytes) } }
        func below(_ b: Big, _ rel: String, beside: Marks) -> Spot {
            var s = spot(b, rel.isEmpty ? places.home : "\(places.home)/\(rel)")
            if s.thing == true { return s }
            switch Rules.home(rel, dir: b.dir, beside: beside, inside: b.marks).how {
            case .hide: s.hidden = true
            case .unit: break
            case .open, .dig:
                guard b.dir else { break }
                s.kids = b.kids.map { below($0, rel.isEmpty ? $0.name : "\(rel)/\($0.name)", beside: b.marks) } + small(b)
                if b.crowded { s.crowded = true }
            }
            return s
        }
        at = Int(scan.date.timeIntervalSince1970 * 1000)
        least = smallest
        gaps = scan.gaps.sorted { $0.path < $1.path }
        var apps: Spot?
        if let b = scan.apps {
            apps = spot(b, places.apps)
            apps!.kids = b.kids.map { kid in
                var s = spot(kid, "\(places.apps)/\(kid.name)")
                if Rules.application(kid.name, top: false).how == .hide { s.hidden = true }
                return s
            } + small(b)
            if b.crowded { apps!.crowded = true }
        }
        roots = [Root(path: places.home, spot: below(home, "", beside: [])), Root(path: places.apps, spot: apps)]
    }

    /// Looks for things of earlier scans that this one cannot answer for: they lay in a folder that has become too
    /// small to be written down name by name. Blocks for one question to the disk each.
    public mutating func look(for things: Set<String>) {
        let seen = Seen(self)
        gone = things.filter { path in
            var st = stat()
            guard case .below = seen.size(of: path) else { return false }
            return lstat(path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
        }.sorted()
    }

    /// What stood on the map, by path.
    public var things: Set<String> { Set(Seen(self).all.filter { $0.value.thing == true }.keys) }
}

/// A snapshot by path.
struct Seen {
    let least: UInt64
    private(set) var all: [String: Snapshot.Spot] = [:]
    let gaps: [String: Gap.Why]
    private let gone: Set<String>
    private let roots: [String]

    init(_ s: Snapshot) {
        least = s.least
        gaps = Dictionary(s.gaps.map { ($0.path, $0.why) }) { a, _ in a }
        gone = Set(s.gone)
        roots = s.roots.map(\.path)
        for root in s.roots { if let spot = root.spot { add(spot, root.path) } }
    }

    private mutating func add(_ spot: Snapshot.Spot, _ path: String) {
        for kid in spot.kids ?? [] { add(kid, "\(path)/\(kid.name)") }
        var one = spot
        // Only whether it was listed matters from here on.
        if one.kids != nil { one.kids = [] }
        all[path] = one
    }

    /// What this scan knows about a path. Nothing is a zero that was not measured.
    func size(of path: String) -> Growth.Size {
        guard let root = roots.first(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return .outside }
        if let spot = all[path] { return spot.hidden == true ? .outside : .exact(spot.bytes) }
        var at = path
        while true {
            if let why = gaps[at] { return why == .hidden || why == .elsewhere ? .outside : .unread }
            // The nearest folder above that was written down answers.
            if let spot = all[at] {
                if spot.hidden == true { return .outside }
                let most = spot.kids == nil ? spot.bytes : least
                return spot.kids != nil && spot.crowded != true || gone.contains(path) ? .none : .below(most)
            }
            guard at != root else { return .none }
            at = (at as NSString).deletingLastPathComponent
        }
    }

    func gaps(in path: String) -> Set<Gap> { Set(gaps.filter { $0.key == path || $0.key.hasPrefix(path + "/") }.map { Gap(path: $0.key, why: $0.value) }) }
}

/// What has changed between two scans. Things never overlap, so the sums are honest.
public struct Growth: Sendable, Equatable {
    /// What one scan knows about a path.
    public enum Size: Sendable, Equatable {
        case exact(UInt64)
        /// Looked for and not there.
        case none
        /// It took no more than this, or was not there.
        case below(UInt64)
        case unread
        case outside
    }

    /// Why two sizes cannot be compared.
    public enum Doubt: Sendable, Equatable {
        /// Something in it, or all of it, could be read in only one of the scans.
        case access
        /// Only one of the scans looked there.
        case scope
        /// Files with several names count where they are met first, and that explains the difference.
        case names
        /// The scan where it was small did not write down enough.
        case detail
    }

    public enum Kind: Sendable, Equatable {
        case grew, shrank, appeared, gone
        /// It was too small for the map, or was not there. The difference is the least it can be.
        case rose
        case fell
        case unclear(Doubt)
    }

    public struct Change: Identifiable, Sendable, Equatable {
        public var path: String, before: Size, after: Size, kind: Kind
        /// Nil when the sizes cannot be compared.
        public var delta: Int64?
        /// Some of it could not be read, in both scans alike.
        public var partly = false
        /// Both sizes are known, and only one was big enough for the map.
        public var crossed = false
        public var id: String { path }
        public var isAtLeast: Bool { kind == .rose || kind == .fell }
        fileprivate var most: UInt64 { [before, after].map { if case .exact(let n) = $0 { n } else { 0 } }.max()! }
    }

    /// Less than this is no change.
    static let noise: UInt64 = 1_000_000

    /// The largest increase first, the largest decrease last.
    public var changes: [Change] = []
    /// Cannot be compared; the biggest first.
    public var unclear: [Change] = []
    /// Things with the same size in both.
    public var same = 0
    /// Folders that were closed only in the earlier scan, only in the later one, and in both.
    public var opened = 0, closed = 0, stayedClosed = 0
    /// The scans did not look in the same places.
    public var scopeDiffers = false

    /// The sum of the increases, or of the decreases. `isAtLeast`: a part of it is only the least it can be.
    public func sum(up: Bool) -> (bytes: UInt64, isAtLeast: Bool) {
        let list = changes.filter { (($0.delta ?? 0) > 0) == up }
        return (list.reduce(0) { $0 + ($1.delta ?? 0).magnitude }, list.contains(where: \.isAtLeast))
    }

    public init(from old: Snapshot, to new: Snapshot) {
        let a = Seen(old), b = Seen(new)
        let paths = Set((Array(a.all) + Array(b.all)).filter { $0.value.thing == true }.map(\.key))
        for path in paths where !Self.liesInside(path, paths) {
            guard let c = Self.compare(path, a, b) else { same += 1; continue }
            if c.delta == nil { unclear.append(c) } else { changes.append(c) }
        }
        changes.sort { ($1.delta!, $0.path) < ($0.delta!, $1.path) }
        unclear.sort { ($1.most, $0.path) < ($0.most, $1.path) }
        func shut(_ s: Snapshot) -> Set<String> { Set(s.gaps.filter(\.isUnread).map(\.path)) }
        func left(_ s: Snapshot) -> Set<String> { Set(s.gaps.filter { !$0.isUnread }.map(\.path)) }
        // A closed folder that was not there in the other scan has not been opened or closed.
        opened = shut(old).subtracting(shut(new)).count { b.size(of: $0) != .none }
        closed = shut(new).subtracting(shut(old)).count { a.size(of: $0) != .none }
        stayedClosed = shut(old).intersection(shut(new)).count
        // A private folder that has just come or gone is only a new gap; a place that one scan passed by and the other read is another scope.
        scopeDiffers = old.least != new.least || Set(old.roots.map(\.path)) != Set(new.roots.map(\.path))
            || left(old).contains { b.all[$0] != nil } || left(new).contains { a.all[$0] != nil }
    }

    /// Of two things, one in the other, the outer one stands for both.
    private static func liesInside(_ path: String, _ all: Set<String>) -> Bool {
        var up = (path as NSString).deletingLastPathComponent
        while up.count > 1 {
            if all.contains(up) { return true }
            up = (up as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Nil when nothing has changed.
    private static func compare(_ path: String, _ a: Seen, _ b: Seen) -> Change? {
        let before = a.size(of: path), after = b.size(of: path)
        let was = a.gaps(in: path), now = b.gaps(in: path)
        func unclear(_ why: Doubt) -> Change { Change(path: path, before: before, after: after, kind: .unclear(why)) }
        /// What may count here in one scan and elsewhere in the other.
        let loose = max(a.all[path]?.elsewhere ?? 0, b.all[path]?.elsewhere ?? 0)
        func change(_ kind: Kind, _ bytes: UInt64, up: Bool, crossed: Bool = false) -> Change {
            Change(path: path, before: before, after: after, kind: kind, delta: up ? Int64(clamping: bytes) : -Int64(clamping: bytes), partly: was.union(now).contains(where: \.isUnread), crossed: crossed)
        }
        /// What only one of the scans could not look into. The size of that scan leaves it out, and so does its limit.
        let other = was.symmetricDifference(now)
        switch (before, after) {
        case (.exact, .exact) where !other.isEmpty, (.below, .exact) where !other.isEmpty, (.exact, .below) where !other.isEmpty:
            return unclear(other.contains(where: \.isUnread) ? .access : .scope)
        case (.exact(let x), .exact(let y)):
            let d = x > y ? x - y : y - x
            if d < noise { return nil }
            if d <= loose { return unclear(.names) }
            return change(y > x ? .grew : .shrank, d, up: y > x, crossed: (x < a.least) != (y < b.least))
        case (.none, .exact(let y)): return change(.appeared, y, up: true)
        case (.exact(let x), .none): return change(.gone, x, up: false)
        case (.below(let most), .exact(let y)): return y <= most ? unclear(.detail) : y - most <= loose ? unclear(.names) : change(.rose, y - most, up: true)
        case (.exact(let x), .below(let most)): return x <= most ? unclear(.detail) : x - most <= loose ? unclear(.names) : change(.fell, x - most, up: false)
        case (.outside, _), (_, .outside): return unclear(.scope)
        default: return unclear(.access)
        }
    }
}

/// The finished scans on this Mac, one file each in a folder of Ahti's own. Touches nothing else.
public struct ScanHistory: Sendable {
    public struct Saved: Identifiable, Sendable, Hashable {
        /// The name of the file.
        public var id: String, date: Date, bytes: UInt64
    }
    public enum Outcome: Sendable, Equatable {
        case saved(Saved)
        /// Not kept, and nothing gave way to it.
        case tooBig(UInt64)
        case failed(String)
    }
    public enum Failure: Error { case unreadable }

    let folder: URL
    public let most: Int
    public let room: UInt64
    public init(folder: URL, most: Int = 20, room: UInt64 = 50_000_000) { self.folder = folder; self.most = most; self.room = room }

    /// The newest first. Files that Ahti has not made are not in it.
    public func list() -> [Saved] {
        guard (try? SafeFile.check(folder)) != nil else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap(saved).sorted { ($1.date, $1.id) < ($0.date, $0.id) }
    }

    private func saved(_ name: String) -> Saved? {
        var st = stat()
        guard let m = name.wholeMatch(of: /scan-([0-9]{13})-[0-9a-f]{8}\.json/), let at = Double(m.1), lstat(path(name), &st) == 0, st.st_mode & S_IFMT == S_IFREG else { return nil }
        return Saved(id: name, date: Date(timeIntervalSince1970: at / 1000), bytes: UInt64(max(0, st.st_size)))
    }
    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    /// A file that is cut off or that another version wrote is not a scan.
    public func load(_ id: Saved.ID) throws -> Snapshot {
        try SafeFile.check(folder)
        guard let one = saved(id), one.bytes <= room else { throw Failure.unreadable }
        let got = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: URL(fileURLWithPath: path(id))))
        guard got.format == Snapshot.format else { throw Failure.unreadable }
        return got
    }

    /// Everything that stood on the map in the scans that are kept.
    public func things() -> Set<String> { list().reduce(into: []) { $0.formUnion((try? load($1.id))?.things ?? []) } }

    /// Writes one more and lets the oldest go, as long as there are too many of them or they take too much.
    public func save(_ s: Snapshot) -> Outcome {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            let data = try encoder.encode(s)
            guard data.count <= room else { return .tooBig(UInt64(data.count)) }
            let name = "scan-\(String(format: "%013ld", s.at))-\(UUID().uuidString.prefix(8).lowercased()).json"
            try SafeFile.write(data, to: folder.appendingPathComponent(name))
            guard let new = saved(name) else { throw Failure.unreadable }
            var kept = list().filter { $0.id != name }
            while kept.count + 1 > most || kept.reduce(new.bytes, { $0 + $1.bytes }) > room, let oldest = kept.popLast() {
                // What cannot go leaves no place for the new one.
                if !remove(oldest.id) { _ = remove(name); throw SafeFileError.cannotWrite(folder.path) }
            }
            return .saved(new)
        } catch { return .failed(error.localizedDescription) }
    }

    /// True when it is no longer there.
    @discardableResult
    public func remove(_ id: Saved.ID) -> Bool {
        guard (try? SafeFile.check(folder)) != nil, saved(id) != nil else { return false }
        return unlink(path(id)) == 0
    }

    @discardableResult
    public func removeAll() -> Bool { list().map { remove($0.id) }.allSatisfy { $0 } }
}
