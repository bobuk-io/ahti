import Foundation

/// A folder or file that someone called by its path instead of choosing it on the map: what the
/// person asked the agent to add. The path is only words until the disk and the rules agree with it.
public enum Named {
    public enum Found: Sendable, Equatable { case path(String), no(String) }

    /// Whether the path may become a thing. A few looks at the disk, nothing is measured.
    public static func find(_ said: String, _ places: Places) -> Found {
        var path = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("~/") { path = places.home + path.dropFirst(1) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard path.hasPrefix("/"), !path.contains("\0"), !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return .no(L("Unclear path")) }
        // The rules first: a private place does not even tell whether it is there.
        if let rel = places.rel(path), !Rules.mayRemove(rel) { return .no(L("Ahti does not touch this folder")) }
        var st = stat()
        guard lstat(path, &st) == 0 else { return .no(L("Not found")) }
        if st.st_mode & S_IFMT == S_IFLNK { return .no(L("This is a link")) }
        // The disk does not mind "github" for "GitHub", but the map compares paths letter by letter.
        guard let real = canonical(path), let home = canonical(places.home) else { return .no(L("Not found")) }
        let exact = real.hasPrefix(home + "/") ? places.home + real.dropFirst(home.count) : real
        guard exact.precomposedStringWithCanonicalMapping.lowercased() == path.precomposedStringWithCanonicalMapping.lowercased() else { return .no(L("The path leads through a link")) }
        var it = Item(name: "", path: exact, care: .own, bytes: 0)
        (it.dev, it.ino) = (st.st_dev, st.st_ino)
        // Whatever could not be removed anyway has no place in the list.
        return Remover(places: places).refuse(it).map { .no($0) } ?? .path(exact)
    }

    /// Measures it, whatever its size. Blocks. Nil when it is not there, not allowed or the walk was stopped.
    public static func thing(_ path: String, _ places: Places, progress: Tally, ties: Bool = true, now: Date = .now) -> Item? {
        guard case .path(let path) = find(path, places), !progress.stopped else { return nil }
        let now = Int(now.timeIntervalSince1970), parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let big: Big
        if st.st_mode & S_IFMT == S_IFDIR {
            guard let got = Walker(progress: progress, keep: .depth(0), ties: ties).survey(path) else { return nil }
            big = got
        } else {
            big = Big(name)
            big.dir = false
            big.bytes = UInt64(max(0, st.st_blocks)) * 512
            big.newest = st.st_mtimespec.tv_sec
            (big.dev, big.ino) = (st.st_dev, st.st_ino)
            if let ties = Walker.ties(of: path, progress: progress) { big.ties = ties }
        }
        let beside = ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []).reduce(into: Marks()) { $0.formUnion(.of($1)) }
        var rule = places.rel(path).map { Rules.home($0, dir: big.dir, beside: beside, inside: big.marks) } ?? Rules.application(name, top: false)
        if rule.how == .hide { return nil }
        if rule.how == .open { rule = Rules.own(L("Folder"), L("The files are lost if there are no other copies."), "folder") }
        var it = Item(big, path: path, rule: rule, now: now)
        it.tied = ties
        it.nameBackup(now: now)
        it.askSpotlight(now: now)
        return it
    }

    private static func canonical(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
}
