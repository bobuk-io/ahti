import BobukCore
import Foundation

/// What git says about one repository or worktree, or about one folder in it.
public struct GitState: Sendable, Equatable {
    public var root: String
    /// The folder of the main repository, when this is one of its worktrees: the commits live there.
    public var main: String?
    /// The folder in the repository that was asked about, when it is not the whole of it.
    public var part: String?
    /// Git was told to leave this part alone, so it has no copy.
    public var ignored = false
    /// Nil on a commit without a branch.
    public var branch: String?
    public var changed = 0
    public var new = 0
    /// Files with settings and keys that git does not keep.
    public var secrets: [String] = []
    public var stashes = 0
    /// Commits that go with the folder. By what the last push or fetch has left here, not by asking the server.
    public var lost = 0
    /// Commits of the current branch that no server has; in a worktree they stay in the main repository.
    public var ahead = 0
    public var commits = false
    /// "github.com/acme/app".
    public var remote: String?
    var address: String?
    /// Other worktrees that are still there and stop working without this repository.
    public var worktrees: [String] = []
    public var locked = false
    /// A merge or a rebase stands half done.
    public var halfway = false
    /// Why nothing is known.
    public var trouble: String?
    public var server: Server?
    public enum Server: Sendable, Equatable { case has(missing: Int), gone, silent }

    public init(root: String) { self.root = root }
    public var name: String { (root as NSString).lastPathComponent }
    public var canAsk: Bool { address.map(Git.isServer) == true && part == nil }

    /// What the removal would lose or break. Empty: everything is kept elsewhere. `beside` goes too.
    public func risks(beside: [String] = []) -> [String] {
        if let trouble { return [trouble] }
        var out: [String] = []
        if ignored { return [L("git does not keep this")] }
        if changed + new > 0 { out.append(L("not committed: ") + [changed > 0 ? L("\(changed) changed") : nil, new > 0 ? L("\(new) new") : nil].compactMap { $0 }.joined(separator: ", ")) }
        if halfway { out.append(L("a merge or rebase is not finished")) }
        if !secrets.isEmpty { out.append(L("not in git: \(secrets.prefix(3).joined(separator: ", "))\(secrets.count > 3 ? L(" and \(secrets.count - 3) more") : "")")) }
        if part != nil { return out }
        if locked { out.append(L("the worktree is locked with git worktree lock")) }
        if main != nil {
            if lost > 0 { out.append(L(lost, "%@ commit without a branch|%@ commits without a branch")) }
        } else {
            if remote == nil, commits { out.append(L("no remote, this is the only copy of the history")) }
            else if lost > 0 { out.append(L(lost, "%@ commit not pushed|%@ commits not pushed")) }
            if stashes > 0 { out.append(L("stashed: \(stashes)")) }
            let left = worktrees.filter { w in !beside.contains { w == $0 || w.hasPrefix($0 + "/") } }
            if !left.isEmpty { out.append(L("worktrees that stop working: \(left.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))\(left.count > 3 ? L(" and \(left.count - 3) more") : "")")) }
        }
        switch server {
        case .gone: out.append(L("the server does not have this repository or it is closed"))
        case .has(let missing) where missing > 0 && lost == 0 && main == nil: out.append(L(missing, "%@ commit is not on the server|%@ commits are not on the server"))
        default: break
        }
        return out
    }

    /// One line about what it is and how it stands.
    public func text(beside: [String] = []) -> String {
        let risks = risks(beside: beside)
        if part != nil { return L("Part of the repository “\(name)”: \(risks.isEmpty ? L("all committed") : risks.joined(separator: "; "))") }
        let what = main.map { L("Worktree of “\(($0 as NSString).lastPathComponent)”") } ?? L("Repository")
        let at = branch.map { L(", branch \($0)") } ?? (trouble == nil && commits ? L(", no branch") : "")
        if !risks.isEmpty { return "\(what)\(at): \(risks.joined(separator: "; "))" }
        let kept = main != nil ? L("all committed, \(branch == nil ? L("the commits stay") : L("the branch stays"))\(remote != nil && ahead > 0 ? L(", not pushed: \(ahead)") : "")")
            : !commits ? L("no commits yet") : remote.map { address.map(Git.isFolder) == true ? L("all pushed to the folder “\($0)”") : L("all pushed to \($0)") } ?? L("all pushed")
        let asked = switch server { case .has(missing: 0): L(". The server confirms"); case .silent: L(". The server did not answer"); default: "" }
        return "\(what)\(at): \(kept)\(asked)"
    }

    /// The same for the agent: no address of a server.
    var words: String {
        if trouble != nil { return "git repository, could not be checked" }
        var out = [main.map { "worktree of \(($0 as NSString).lastPathComponent)" } ?? "git repository", branch.map { "branch \($0)" } ?? "no branch"]
        if part != nil { out = ["part of git repository \(name)"]; if ignored { return out[0] + ", ignored by git" } }
        out.append(changed + new > 0 ? "uncommitted: \(changed + new)" : "all committed")
        if part == nil {
            if main != nil { if lost > 0 { out.append("commits without a branch: \(lost)") } }
            else { out.append(remote == nil ? "no remote" : lost > 0 ? "unpushed commits: \(lost)" : "all pushed"); if stashes > 0 { out.append("stashes: \(stashes)") } }
            if locked { out.append("locked") }
            if !worktrees.isEmpty { out.append("has worktrees: \(worktrees.prefix(12).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))") }
        }
        return out.joined(separator: ", ")
    }
}

/// Everything git knows about one thing on the map: it may hold several repositories, or lie in one.
public struct GitReport: Sendable, Equatable {
    public var states: [GitState]
    /// There were too many folders to look into all of them.
    public var cut = false
    /// Set when it is a build: then `states` are the repositories in it that no package manager made.
    public var build: Build?
    public init(states: [GitState], cut: Bool = false, build: Build? = nil) { self.states = states; self.cut = cut; self.build = build }

    /// What in a build no tool makes again.
    public struct Build: Sendable, Equatable {
        /// Names of files with keys.
        public var keys: [String] = []
        /// Files that the repository around it keeps.
        public var tracked = 0
        /// A part of it could not be read.
        public var unread = false
        /// Why git says nothing about it, though it lies in a repository.
        public var trouble: String?

        var risks: [String] {
            var out: [String] = []
            if !keys.isEmpty { out.append(L("keys that no build makes again: \(keys.prefix(3).joined(separator: ", "))\(keys.count > 3 ? L(" and \(keys.count - 3) more") : "")")) }
            if tracked > 0 { out.append(L(tracked, "%@ file belongs to the project itself, git keeps it|%@ files belong to the project itself, git keeps them")) }
            if let trouble { out.append(trouble) }
            if unread { out.append(L("a part of it could not be read, there may be more in it")) }
            return out
        }
    }

    public func risks(beside: [String] = []) -> [String] {
        let bad = states.map { ($0, $0.risks(beside: beside)) }.filter { !$0.1.isEmpty }
        var out = build.map { b in b.risks + bad.map { L("the repository “\($0.0.name)” inside: \($0.1.joined(separator: ", "))") } }
            ?? (states.count == 1 ? bad.flatMap(\.1) : bad.map { "\($0.0.name): \($0.1.joined(separator: "; "))" })
        if cut { out.append(L("too many repositories inside, not all were checked")) }
        return out
    }
    public func text(beside: [String] = []) -> String {
        if build != nil {
            let risks = risks(beside: beside)
            return risks.isEmpty ? L("Only a build") : L("Not only a build: \(risks.joined(separator: "; "))")
        }
        if states.count == 1, !cut { return states[0].text(beside: beside) }
        let bad = states.filter { !$0.risks(beside: beside).isEmpty }
        let many = L(states.count, "Holds %@ repository|Holds %@ repositories")
        return "\(many)\(cut ? L(" or more") : ""): " + (bad.isEmpty ? L("everything is saved") : L("not everything is saved in \(bad.prefix(3).map(\.name).joined(separator: ", "))\(bad.count > 3 ? L(" and \(bad.count - 3) more") : "")"))
    }
    var words: String {
        if let build {
            let unsaved = states.filter { !$0.risks().isEmpty }.count
            let bad = [build.keys.isEmpty ? nil : "files with keys: \(build.keys.count)", build.tracked > 0 ? "files kept by git: \(build.tracked)" : nil,
                       unsaved > 0 ? "git repositories with unsaved work: \(unsaved)" : nil, build.trouble != nil || build.unread || cut ? "could not be fully checked" : nil].compactMap { $0 }
            return bad.isEmpty ? "only a build" : "not only a build, " + bad.joined(separator: ", ")
        }
        return states.count == 1 ? states[0].words : "holds \(states.count) git repositories, with unsaved work: \(states.filter { !$0.risks().isEmpty }.count)"
    }
}

/// Asks git and never changes anything. A repository may have come from anywhere, and its own settings
/// can name programs: hooks, a file monitor and filters are switched off, and only `ls-remote`, on the
/// person's click, goes to a server, outside of the repository.
public struct Git: Sendable {
    let places: Places
    let program: String?
    /// Seconds one question may take.
    let limit: TimeInterval
    public init(places: Places, limit: TimeInterval = 30) { self.places = places; program = places.git; self.limit = limit }

    // MARK: Where

    static func has(_ path: String) -> Bool { var st = stat(); return lstat(path + "/.git", &st) == 0 && st.st_mode & S_IFMT != S_IFLNK }

    /// The repository that holds this path, below the home folder.
    public func root(of path: String) -> String? {
        var at = path
        while places.rel(at) != nil {
            if (at as NSString).lastPathComponent != ".git", Self.has(at) { return at }
            at = (at as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Whether git has something to say before this one goes: caches and programs come back anyway, and a build has `check`.
    public func matters(_ it: Item) -> Bool { it.folder && !it.build && !it.fixed && it.order == nil && it.parts.isEmpty && (it.care == .own || it.care == .unknown) && places.rel(it.path) != nil }

    static let deep = 4, most = 40, looks = 6000
    private static let skipped: Set<String> = [".git", "node_modules", "target", ".build", "DerivedData", "Pods", ".venv", "venv"]

    /// Repositories in a folder, itself first. Blocks.
    func roots(in path: String) -> (roots: [String], cut: Bool) {
        var out: [String] = [], left = Self.looks, next = [path]
        for depth in 0...Self.deep {
            var below: [String] = []
            for p in next {
                left -= 1
                if left < 0 || out.count >= Self.most { return (out, true) }
                if Self.has(p) { out.append(p) }
                guard depth < Self.deep, let list = opendir(p) else { continue }
                defer { closedir(list) }
                while let e = readdir(list) {
                    guard e.pointee.d_type == DT_DIR else { continue }
                    let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) { String(cString: $0) } }
                    if name != ".", name != "..", !Self.skipped.contains(name), !Rules.isPackage(name) { below.append("\(p)/\(name)") }
                }
            }
            next = below.sorted()
        }
        return (out, false)
    }

    // MARK: Builds

    /// Builds by the repository around them, so that one question answers for all of them; nil holds those that lie in none.
    public func byRepository(_ builds: [Item]) async -> [(root: String?, builds: [Item])] {
        Dictionary(grouping: builds, by: around).map { ($0.key, $0.value) }.sorted { $0.0 ?? "" < $1.0 ?? "" }
    }

    /// The repository a build lies in, the home folder too. A `.git` that is a link or cannot be seen counts: then git has to answer.
    private func around(_ it: Item) -> String? {
        var at = (it.path as NSString).deletingLastPathComponent
        while at == places.home || places.rel(at) != nil {
            var st = stat()
            if lstat(at + "/.git", &st) == 0 || errno != ENOENT { return at }
            at = (at as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Whether these builds, all of one repository or of none, are only builds. Goes by what the walk met in
    /// them (`Item.finds`) and reads no folder again. A report without risks passes a build; no answer is a risk.
    public func check(_ builds: [Item], in root: String?) async -> [Item.ID: GitReport] {
        var out: [Item.ID: GitReport] = [:]
        let kept: [Item.ID: Int]?
        if let root { kept = await tracked(builds, in: root) } else { kept = [:] }
        for it in builds {
            var report = GitReport(states: [], build: .init(keys: it.finds.keys.map { ($0 as NSString).lastPathComponent }.sorted(), tracked: kept?[it.id] ?? 0, unread: it.finds.unread))
            if kept == nil { report.build?.trouble = program == nil ? L("git not found, it cannot be checked") : L("git could not check this") }
            for repo in it.finds.repos.sorted() where !Self.isCopy(repo) {
                if report.states.count == Self.most { report.cut = true; break }
                report.states.append(await state(repo))
            }
            out[it.id] = report
        }
        return out
    }

    /// How many files of each build git keeps; one build may lie in another, and a file counts for both. Nil when git did not answer for this very repository.
    private func tracked(_ builds: [Item], in root: String) async -> [Item.ID: Int]? {
        guard await answers(for: root) else { return nil }
        // The disk does not tell "Target" from "target", and the index holds what was written there first.
        var ids: [String: Set<Item.ID>] = [:], paths: [String] = []
        for it in builds {
            for path in it.parts.isEmpty ? [it.path] : it.parts.map(\.path) {
                let rel = String(path.dropFirst(root.count + 1))
                paths.append(":(icase,literal)" + rel)
                ids[rel.lowercased(), default: []].insert(it.id)
            }
        }
        guard let files = await run(root, ["ls-files", "-z", "--cached", "--"] + paths) else { return nil }
        var out: [Item.ID: Int] = [:]
        // In a merge that stopped git names one file several times.
        for file in Set(files.split(separator: "\0")) {
            var at = Substring(file.lowercased()), around: Set<Item.ID> = []
            while true {
                around.formUnion(ids[String(at)] ?? [])
                guard let cut = at.lastIndex(of: "/") else { break }
                at = at[..<cut]
            }
            // Whatever git names is in one of them.
            if around.isEmpty { return nil }
            for id in around { out[id, default: 0] += 1 }
        }
        return out
    }

    /// A broken `.git` makes git answer for the repository above, and settings can point it at another folder.
    private func answers(for root: String) async -> Bool {
        guard let top = await run(root, ["rev-parse", "--show-toplevel"]), let real = Self.real(root) else { return false }
        return Self.real(String(top.dropLast())) == real
    }

    // MARK: Single files

    public enum Kept: Sendable, Equatable {
        case no, tracked
        /// It lies in a repository that gave no answer. That is never a no.
        case unknown
    }

    /// Whether git keeps these files. One question for each repository around them, whatever their number. A file may
    /// lie in several, one in another, and the index of the outer one can still hold it.
    public func kept(_ paths: [String]) async -> [String: Kept] {
        var folders: [String: [String]] = [:], groups: [String: [String]] = [:]
        for path in paths {
            let folder = (path as NSString).deletingLastPathComponent
            let roots = folders[folder] ?? repositories(around: folder)
            folders[folder] = roots
            for r in roots { groups[r, default: []].append(path) }
        }
        var out = Dictionary(paths.map { ($0, Kept.no) }) { a, _ in a }
        var left = groups.keys.sorted()[...]
        while !left.isEmpty {
            let now = left.prefix(4)
            left = left.dropFirst(4)
            let got = await withTaskGroup(of: (String, Set<String>?).self) { all in
                for root in now { all.addTask { (root, await index(of: root)) } }
                return await all.reduce(into: [String: Set<String>]()) { if let files = $1.1 { $0[$1.0] = files } }
            }
            for root in now {
                for path in groups[root] ?? [] {
                    guard let files = got[root] else { if out[path] == .no { out[path] = .unknown }; continue }
                    if files.contains(Self.plain(path.dropFirst(root.count + 1))) { out[path] = .tracked }
                }
            }
        }
        return out
    }

    /// The disk does not tell "Ü" from "ü" or one spelling of it from the other, and the index holds what was written there first.
    private static func plain(_ rel: some StringProtocol) -> String { rel.precomposedStringWithCanonicalMapping.lowercased() }

    /// Everything the index of this very repository holds. Nil when the answer is missing, cut off or no list of paths.
    private func index(of root: String) async -> Set<String>? {
        guard await answers(for: root), let said = await run(root, ["ls-files", "-z", "--cached"], outputLimit: 64 << 20) else { return nil }
        guard said.isEmpty || said.hasSuffix("\0"), !said.contains("\u{FFFD}") else { return nil }
        let files = said.split(separator: "\0", omittingEmptySubsequences: false).dropLast()
        return files.contains { $0.isEmpty || $0.hasPrefix("/") || $0 == ".." || $0.hasPrefix("../") } ? nil : Set(files.map(Self.plain))
    }

    /// Every repository around a folder, itself and the home folder too. As in `around`, what cannot be seen counts.
    private func repositories(around folder: String) -> [String] {
        var at = folder, out: [String] = []
        while at == places.home || places.rel(at) != nil {
            var st = stat()
            if lstat(at + "/.git", &st) == 0 || errno != ENOENT { out.append(at) }
            at = (at as NSString).deletingLastPathComponent
        }
        return out
    }

    /// A package that SwiftPM or Xcode has cloned for itself: it lies where they put it and takes its history from
    /// their mirror beside it. A clone someone made there by hand, and a copy with commits of its own, are not such.
    static func isCopy(_ path: String) -> Bool {
        let p = path.components(separatedBy: "/")
        var st = stat()
        for i in p.indices where (p[i] == ".build" || p[i] == "SourcePackages") && p.count > i + 2 {
            let base = p[...i].joined(separator: "/"), top = "\(base)/\(p[i + 1])/\(p[i + 2])"
            if p[i + 1] == "repositories" { return p.count == i + 3 && p[i + 2].firstMatch(of: /-[0-9a-f]{8}$/) != nil && lstat(top + "/.git", &st) != 0 }
            guard p[i + 1] == "checkouts" else { continue }
            let objects = top + "/.git/objects", files = FileManager.default
            guard let from = try? String(contentsOfFile: objects + "/info/alternates", encoding: .utf8).split(separator: "\n"), !from.isEmpty,
                  from.allSatisfy({ $0.firstMatch(of: /\/(\.build|SourcePackages)\/repositories\/[^\/]+-[0-9a-f]{8}\/objects$/) != nil }),
                  let own = try? files.contentsOfDirectory(atPath: objects), Set(own).isSubset(of: ["info", "pack"]),
                  ((try? files.contentsOfDirectory(atPath: objects + "/pack")) ?? []).isEmpty else { return false }
            if p.count == i + 3 { return true }
            // Its submodules keep their history in it.
            guard let link = try? String(contentsOfFile: path + "/.git", encoding: .utf8), link.hasPrefix("gitdir: ") else { return false }
            let to = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            return ((to.hasPrefix("/") ? to : path + "/" + to) as NSString).standardizingPath.hasPrefix(top + "/.git/modules/")
        }
        return false
    }

    // MARK: Asking

    /// Nil when git has nothing to do with it.
    public func report(_ it: Item) async -> GitReport? {
        guard matters(it) else { return nil }
        // Its history alone: the folder around it is what git is asked about.
        if (it.path as NSString).lastPathComponent == ".git" { return GitReport(states: [await state((it.path as NSString).deletingLastPathComponent)]) }
        let (roots, cut) = roots(in: it.path)
        var states: [GitState] = []
        for r in roots { states.append(await state(r)) }
        if !Self.has(it.path), let up = root(of: it.path) { states.insert(await state(up, part: it.path), at: 0) }
        return states.isEmpty && !cut ? nil : GitReport(states: states, cut: cut)
    }

    public func state(_ root: String, part: String? = nil) async -> GitState {
        var out = GitState(root: root)
        out.part = part
        guard program != nil else { out.trouble = L("git not found, it cannot be checked"); return out }
        // A worktree whose repository is gone: git itself only says "not a repository".
        var st = stat()
        if lstat(root + "/.git", &st) == 0, st.st_mode & S_IFMT == S_IFREG, let link = try? String(contentsOfFile: root + "/.git", encoding: .utf8), link.hasPrefix("gitdir: ") {
            let to = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            if lstat(to.hasPrefix("/") ? to : root + "/" + to, &st) != 0 { out.trouble = L("the main repository is gone, it cannot be checked"); return out }
        }
        let failed = L("git could not check this")
        guard let settings = await run(root, ["config", "--show-scope", "--includes", "-z", "--get-regexp", #"^(filter\..*|remote\..*\.url)$"#], fine: [0, 1]) else { out.trouble = failed; return out }
        let (off, address) = Self.read(settings: settings)
        guard let lines = await run(root, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir", "--absolute-git-dir"], off)?.split(separator: "\n").map(String.init),
              // Its own settings may point git at another folder.
              lines.count == 3, Self.real(lines[0]) == Self.real(root) else { out.trouble = failed; return out }
        let common = lines[1], own = lines[2]
        if common != own { out.main = common.hasSuffix("/.git") ? String(common.dropLast(5)) : common }
        out.address = address
        out.remote = address.map(Self.name)
        out.halfway = ["rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD"].contains { lstat("\(own)/\($0)", &st) == 0 }
        let paths = part.map { ["--", String($0.dropFirst(root.count + 1))] } ?? []
        guard let status = await run(root, ["--literal-pathspecs", "status", "--porcelain=v2", "--branch", "--show-stash", "-z", "--untracked-files=normal", "--ignored=traditional", "--ignore-submodules=dirty"] + paths, off) else {
            out.trouble = failed; return out
        }
        out.read(status: status)
        if part != nil { return out }
        func count(_ what: [String]) async -> Int? { await run(root, ["rev-list", "--count"] + what, off).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        if out.commits {
            let refs = out.main != nil ? ["HEAD", "--not", "--branches", "--tags", "--remotes"] : ["HEAD", "--branches", "--tags", "--not", "--remotes"]
            guard let lost = await count(refs), let ahead = await count(["HEAD", "--not", "--remotes"]) else { out.trouble = failed; return out }
            (out.lost, out.ahead) = (lost, ahead)
        }
        guard let trees = await run(root, ["worktree", "list", "--porcelain"], off) else { out.trouble = failed; return out }
        let here = Self.real(root)
        for tree in trees.components(separatedBy: "\n\n") {
            let lines = tree.split(separator: "\n").map(String.init)
            guard let path = lines.first(where: { $0.hasPrefix("worktree ") })?.dropFirst(9) else { continue }
            if Self.real(String(path)) == here { out.locked = lines.contains { $0 == "locked" || $0.hasPrefix("locked ") } }
            else if out.main == nil, lstat("\(path)/.git", &st) == 0 {
                // As the map writes it, also when the home folder is behind a link.
                let home = Self.real(places.home) ?? places.home
                out.worktrees.append(path.hasPrefix(home + "/") ? places.home + path.dropFirst(home.count) : String(path))
            }
        }
        return out
    }

    /// Asks the server whether it has what is here. Only on the person's click.
    public func ask(_ s: GitState) async -> GitState {
        var out = s
        guard let address = s.address, Self.isServer(address), let program else { return s }
        var env = environment
        env["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]
        env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=10"
        env["GIT_ALLOW_PROTOCOL"] = "https:ssh"
        // From the root of the disk: the settings of the repository have no say here.
        let end = await ChildProcess.run(ChildProcessRequest(executable: program, arguments: ["ls-remote", "--heads", "--tags", "--", address], environment: env, workingDirectory: "/", timeLimit: 30))
        guard case .exited(0) = end.end, !end.stdoutCut else {
            let said = end.stderrText.lowercased()
            out.server = ["not found", "does not exist", "could not read username", "permission denied", "access denied", "authentication failed"].contains(where: said.contains) ? .gone : .silent
            return out
        }
        let ids = Set(end.stdoutText.split(separator: "\n").compactMap { $0.split(separator: "\t").first.map(String.init) }).filter { $0.count >= 40 && $0.allSatisfy(\.isHexDigit) }
        guard s.commits else { out.server = .has(missing: 0); return out }
        let mine = s.main == nil ? ["HEAD", "--branches"] : ["HEAD"]
        let (off, _) = Self.read(settings: await run(s.root, ["config", "--show-scope", "--includes", "-z", "--get-regexp", #"^filter\..*$"#], fine: [0, 1]) ?? "")
        let count = await run(s.root, ["rev-list", "--count", "--ignore-missing"] + mine + ["--not"] + ids.sorted().prefix(5000), off).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        out.server = count.map { .has(missing: $0) } ?? .silent
        return out
    }

    // MARK: Running

    private var environment: [String: String] {
        ["HOME": places.home, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/true",
         "SSH_ASKPASS_REQUIRE": "never", "GIT_NO_LAZY_FETCH": "1", "GIT_PAGER": "cat"]
    }

    /// `off` are settings that would start programs; the environment wins over the files of the repository.
    private func run(_ root: String, _ arguments: [String], _ off: [String] = [], fine: Set<Int32> = [0], outputLimit: Int = 16 << 20) async -> String? {
        guard let program else { return nil }
        var env = environment
        let set = [("core.fsmonitor", "false"), ("core.hooksPath", "/dev/null")] + off.map { ($0, $0.hasSuffix(".required") ? "false" : "") }
        env["GIT_CONFIG_COUNT"] = "\(set.count)"
        for (n, (key, value)) in set.enumerated() { env["GIT_CONFIG_KEY_\(n)"] = key; env["GIT_CONFIG_VALUE_\(n)"] = value }
        let end = await ChildProcess.run(ChildProcessRequest(executable: program, arguments: arguments, environment: env, workingDirectory: root, timeLimit: limit, outputLimit: outputLimit))
        guard case .exited(let code) = end.end, fine.contains(code), !end.stdoutCut else { return nil }
        return end.stdoutText
    }

    // MARK: Reading the answers

    /// Filters that the repository itself has set, to be switched off, and the address of its server.
    static func read(settings: String) -> (off: [String], address: String?) {
        let f = settings.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var off: [String] = [], urls: [(String, String)] = []
        for i in stride(from: 0, to: f.count - 1, by: 2) {
            let cut = f[i + 1].firstIndex(of: "\n") ?? f[i + 1].endIndex
            let key = String(f[i + 1][..<cut]), value = String(f[i + 1][cut...].dropFirst())
            if key.hasPrefix("filter.") { if f[i] == "local" || f[i] == "worktree" { off.append(key) } }
            else if !value.isEmpty { urls.append((key, value)) }
        }
        return (Array(Set(off)).sorted(), (urls.first { $0.0 == "remote.origin.url" } ?? urls.first)?.1)
    }

    static func isServer(_ address: String) -> Bool {
        address.hasPrefix("https://") || address.hasPrefix("ssh://") || address.wholeMatch(of: /[A-Za-z0-9_.][A-Za-z0-9_.-]*@[A-Za-z0-9][A-Za-z0-9.-]*:[^:].*/) != nil
    }

    static func isFolder(_ address: String) -> Bool { !isServer(address) && !address.hasPrefix("http://") && !address.hasPrefix("git://") }

    /// "git@github.com:acme/app.git" is "github.com/acme/app". A name or a password in it is not shown.
    static func name(_ address: String) -> String {
        if isFolder(address) { return ((address.hasSuffix("/.git") ? String(address.dropLast(5)) : address) as NSString).lastPathComponent }
        var s = address
        if let scheme = s.range(of: "://") {
            s = String(s[scheme.upperBound...])
            let host = s.firstIndex(of: "/") ?? s.endIndex
            if let at = s[..<host].lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        } else {
            if let at = s.firstIndex(of: "@") { s = String(s[s.index(after: at)...]) }
            if let colon = s.firstIndex(of: ":") { s.replaceSubrange(colon...colon, with: "/") }
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s.hasSuffix(".git") ? String(s.dropLast(4)) : s
    }

    private static func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
}

extension GitState {
    /// `git status --porcelain=v2 --branch --show-stash -z --ignored`.
    mutating func read(status: String) {
        var skip = false
        for f in status.split(separator: "\0") {
            // A renamed file is followed by its old name.
            if skip { skip = false; continue }
            if f.hasPrefix("# branch.oid ") { commits = !f.hasSuffix("(initial)") }
            else if f.hasPrefix("# branch.head ") { let b = f.dropFirst(14); branch = b == "(detached)" ? nil : String(b) }
            else if f.hasPrefix("# stash ") { stashes = Int(f.dropFirst(8)) ?? 0 }
            else if f.hasPrefix("1 ") || f.hasPrefix("u ") { changed += 1 }
            else if f.hasPrefix("2 ") { changed += 1; skip = true }
            else if f.hasPrefix("? ") { new += 1 }
            else if f.hasPrefix("! ") {
                let path = f.dropFirst(2)
                if let part, let rel = Optional(part.dropFirst(root.count + 1)), path == rel || path == rel + "/" || rel.hasPrefix(path.hasSuffix("/") ? String(path) : path + "/") { ignored = true }
                let name = (String(path) as NSString).lastPathComponent
                if !path.hasSuffix("/"), Self.isSecret(name) { secrets.append(name) }
            }
        }
    }

    static func isSecret(_ name: String) -> Bool {
        if name.hasPrefix(".env") { return ![".env.example", ".env.sample", ".env.template"].contains(name) }
        return [".pem", ".key", ".p8", ".p12", ".jks", ".keystore", ".mobileprovision"].contains { name.lowercased().hasSuffix($0) }
    }
}
