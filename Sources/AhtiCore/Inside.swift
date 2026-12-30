import Foundation

/// What lies in one folder: the level one falls into from the map.
public struct Inside: Sendable {
    public var items: [Item] = []
    /// Everything too small or too private to show.
    public var restBytes: UInt64 = 0
    public var restCount = 0
    public var bytes: UInt64 = 0
    public var ties = Ties()
    /// Why nothing here can be removed one by one.
    public var sealed: String?
    /// Only this program may remove the parts.
    public var tool: Tool?
    /// What Docker said, when this is its build cache.
    public var docker: Docker.Reading?
    /// What the unlisted remainder is, when it has a name.
    public var rest: String?
    /// Must not run while its files are moved.
    public var closes: Program?
    public struct Program: Sendable, Equatable {
        public var ids: [String], name: String
        init(id: String, name: String, more: [String] = []) { ids = [id] + more; self.name = name }
    }
    static let most = 400
}

/// Reads the folder of `item`. Blocks. Nil when it cannot be read or the walk was stopped.
public func look(inside item: Item, _ places: Places, progress: Tally, now: Date = .now) -> Inside? {
    let now = Int(now.timeIntervalSince1970)
    guard item.opens else { return nil }
    let rel = places.rel(item.path)
    // Who knows the folder shows it; when its insides turn out to be strange, it is shown as it is.
    if let got = Tool.of(item.path, rel: rel)?.look(item, places, progress, now: now) { return got }
    guard let rel, !progress.stopped else { return nil }
    if let got = Shelf.of(rel)?.look(item, progress, sealed: Rules.sealed(rel), now: now) { return got }
    guard item.folder, !progress.stopped else { return nil }
    guard let big = Walker(progress: progress, keep: .children).survey(item.path) else { return nil }
    var out = Inside(bytes: big.bytes, ties: big.ties, sealed: Rules.sealed(rel))
    var found: [Item] = []
    for kid in big.kids {
        let path = "\(item.path)/\(kid.name)"
        guard let rule = inherit(item, Rules.home("\(rel)/\(kid.name)", dir: kid.dir, beside: big.marks, inside: kid.marks), kid) else { continue }
        var it = Item(kid, path: path, rule: rule, now: now)
        it.name = name(kid.name, path)
        it.jev = item.jev && rule.care == item.care
        // Whatever lies in a build is a part of it, with the same doubts.
        it.build = item.build || rule.build
        found.append(it)
    }
    out.keep(found)
    for i in out.items.indices { out.items[i].askSpotlight(now: now) }
    return out
}

extension Inside {
    mutating func keep(_ found: [Item]) {
        let sorted = found.sorted { $0.bytes > $1.bytes }
        let low = UInt64(Scale.floor(biggest: sorted.first?.bytes ?? 0))
        items = Array(sorted.prefix { $0.bytes >= low && $0.bytes > 0 }.prefix(Self.most))
        restBytes = bytes - min(bytes, items.reduce(0) { $0 + $1.bytes })
        restCount = found.count - items.count
    }
}

/// A part takes its own rule when there is one; otherwise it is what its folder is. Whatever lies in
/// a recreatable folder is recreatable.
private func inherit(_ parent: Item, _ own: Rule, _ kid: Big) -> Rule? {
    if own.how == .hide { return nil }
    if own.care == .regen, own.how == .unit { return own }
    if parent.care != .regen, own.how != .open { return own }
    return Rule(how: .unit, care: parent.care, what: parent.care == .regen ? parent.what : kid.dir ? L("Folder") : L("File"), after: parent.after,
                symbol: kid.dir ? "folder" : "doc", quiet: parent.quiet)
}

private func name(_ leaf: String, _ path: String) -> String {
    if path.contains("/Xcode/DerivedData/") { return Shelf.project(leaf) }
    if path.hasSuffix("/.npm/\(leaf)"), let name = ["_cacache": L("Downloaded packages"), "_npx": L("npx programs"), "_logs": L("npm logs")][leaf] { return name }
    return leaf.hasSuffix(".app") ? String(leaf.dropLast(4)) : leaf
}

/// The cache of uv, shown by package. Its folders have random names, and uv's documentation forbids
/// removing parts of it by hand, so `uv cache clean PACKAGE` does the work.
public enum UvCache {
    public static func isCache(_ path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: "\(path)/CACHEDIR.TAG"), let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return names.contains { $0.hasPrefix("archive-v") } && names.contains { $0.hasPrefix("wheels-v") || $0.hasPrefix("sdists-v") }
    }

    /// "charset_normalizer-3.5.3.dist-info" is the package "charset-normalizer".
    static func package(_ info: String) -> String? {
        guard info.hasSuffix(".dist-info"), let dash = info.firstIndex(of: "-") else { return nil }
        return normal(String(info[..<dash]))
    }

    /// PEP 503, and nothing that a command line could take for an option.
    static func normal(_ name: String) -> String? {
        let n = name.lowercased().replacing(/[-_.]+/, with: "-")
        return n.wholeMatch(of: /[a-z0-9]([a-z0-9-]*[a-z0-9])?/) == nil ? nil : n
    }

    static func read(_ item: Item, progress: Tally, now: Int) -> Inside? {
        func survey(_ path: String) -> Big? { Walker(progress: progress, keep: .children).survey(path) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: item.path), let whole = survey(item.path) else { return nil }
        var sum: [String: (bytes: UInt64, newest: Int, ties: Ties)] = [:]
        func add(_ package: String, _ b: Big) {
            var now = sum[package] ?? (0, 0, Ties())
            now.bytes += b.bytes
            now.newest = max(now.newest, b.newest)
            now.ties.merge(b.ties)
            sum[package] = now
        }
        for name in names {
            let top = "\(item.path)/\(name)"
            if name.hasPrefix("archive-v") {
                for archive in survey(top)?.kids ?? [] where archive.dir {
                    let inside = (try? FileManager.default.contentsOfDirectory(atPath: "\(top)/\(archive.name)")) ?? []
                    let found = Set(inside.compactMap(package))
                    // Several packages in one archive are an environment, not a package.
                    if found.count == 1, let one = found.first { add(one, archive) }
                }
            } else if name.hasPrefix("wheels-v") || name.hasPrefix("sdists-v") {
                for kid in survey("\(top)/pypi")?.kids ?? [] where kid.dir { if let one = normal(kid.name) { add(one, kid) } }
            }
        }
        if progress.stopped { return nil }
        var out = Inside(bytes: whole.bytes, ties: whole.ties, tool: .uv)
        out.rest = L("Service files")
        out.keep(sum.map { package, v in
            var it = Item(name: package, path: item.path, what: L("Python package"), symbol: "shippingbox", after: L("uv downloads it again when needed."), care: .regen, bytes: v.bytes)
            it.share(v.ties)
            it.quiet = true
            it.idle = days(now, v.newest)
            it.newest = v.newest
            it.order = package
            it.placed = false
            return it
        })
        return out
    }
}
