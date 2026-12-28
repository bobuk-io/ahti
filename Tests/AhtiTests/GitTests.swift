@testable import Ahti
@testable import AhtiCore
import Foundation
import Testing

/// A made-up home with real repositories, made by the git of this Mac and with none of its settings.
final class Repos {
    let home: Home
    let places: Places
    static let program = Places.current.git
    init() throws {
        home = try Home()
        places = Places(home: home.places.home, apps: home.places.apps, git: Self.program)
    }
    func path(_ rel: String) -> String { places.home + "/" + rel }
    @discardableResult func git(_ rel: String, _ arguments: String...) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: try #require(Self.program))
        p.arguments = ["-C", path(rel), "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "-c", "protocol.file.allow=always"] + arguments
        p.environment = ["HOME": places.home, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0, "git \(arguments)")
        return String(decoding: data, as: UTF8.self)
    }
    /// A repository with one commit.
    func make(_ rel: String) throws {
        try home.file("\(rel)/a.txt", 10)
        try git(rel, "init", "-q", "-b", "main"); try commit(rel)
    }
    func commit(_ rel: String) throws { try git(rel, "add", "-A"); try git(rel, "commit", "-qm", "x") }
    /// A server that is only a folder.
    func push(_ rel: String) throws {
        try FileManager.default.createDirectory(atPath: path(".server"), withIntermediateDirectories: true)
        try git("", "init", "-q", "--bare", ".server/x.git"); try git(rel, "remote", "add", "origin", path(".server/x.git")); try git(rel, "push", "-q", "-u", "origin", "main")
    }
    @MainActor var model: Model { Model(places: places, remover: home.remover, key: { "" }) }
}

@Suite(.enabled(if: Repos.program != nil)) struct GitTests {
    @Test func aRepositoryIsSafeOnlyWhenAllOfItIsElsewhere() async throws {
        let r = try Repos(), git = Git(places: r.places), p = r.path("p")
        try r.make("p")
        var s = await git.state(p)
        #expect(s.risks() == ["no remote, this is the only copy of the history"] && s.branch == "main" && s.main == nil)
        try r.push("p")
        s = await git.state(p)
        #expect(s.risks().isEmpty && s.lost == 0 && s.text() == "Repository, branch main: all pushed to the folder “x.git”")
        // A second branch, a stash, a changed and a new file and one that git was told to forget.
        try r.git("p", "checkout", "-qb", "side"); try r.home.file("p/b.txt", 5); try r.commit("p"); try r.git("p", "checkout", "-q", "main")
        try r.home.file("p/a.txt", 11); try r.git("p", "stash", "-q")
        try r.home.file("p/a.txt", 12); try r.home.file("p/new file\nx", 1); try r.home.file("p/.gitignore", 0); try Data(".env\nout/\n".utf8).write(to: URL(fileURLWithPath: p + "/.gitignore"))
        try r.home.file("p/.env", 3); try r.home.file("p/out/x", 3)
        s = await git.state(p)
        #expect(s.risks() == ["not committed: 1 changed, 2 new", "not in git: .env", "1 commit not pushed", "stashed: 1"])
        #expect(s.words == "git repository, branch main, uncommitted: 3, unpushed commits: 1, stashes: 1")
    }

    @Test func aWorktreeLosesOnlyWhatIsNotCommitted() async throws {
        let r = try Repos(), git = Git(places: r.places)
        try r.make("p")
        try r.git("p", "worktree", "add", "-q", "../w", "-b", "wave"); try r.git("p", "worktree", "add", "-q", "--detach", "../d")
        try r.home.file("w/c.txt", 4); try r.commit("w")
        var w = await git.state(r.path("w"))
        #expect(w.risks().isEmpty && w.main == r.path("p") && w.branch == "wave" && w.text().hasPrefix("Worktree of “p”, branch wave: all committed"))
        try r.home.file("w/c.txt", 5)
        try r.git("p", "worktree", "lock", "../w")
        w = await git.state(r.path("w"))
        #expect(w.risks() == ["not committed: 1 changed", "the worktree is locked with git worktree lock"])
        // Without a branch the commits are held by nothing but the worktree.
        try r.home.file("d/e.txt", 4); try r.commit("d")
        let d = await git.state(r.path("d"))
        #expect(d.branch == nil && d.risks() == ["1 commit without a branch"])
        // The main repository holds them both, unless they go with it.
        let p = await git.state(r.path("p"))
        #expect(Set(p.worktrees) == [r.path("w"), r.path("d")] && p.risks().last?.hasPrefix("worktrees that stop working") == true)
        #expect(p.risks(beside: [r.path("w"), r.path("d")]) == ["no remote, this is the only copy of the history"])
        try FileManager.default.removeItem(atPath: r.path("p"))
        #expect(await git.state(r.path("w")).risks() == ["the main repository is gone, it cannot be checked"])
    }

    @Test func foldersAroundAndInsideOfRepositories() async throws {
        let r = try Repos(), git = Git(places: r.places)
        for n in ["all/one", "all/two"] { try r.make(n) }
        try r.git("all/one", "worktree", "add", "-q", ".claude/worktrees/t", "-b", "t")
        try r.home.file("all/node_modules/x/.git/HEAD", 1); try r.home.file("plain/x", 1)
        func item(_ rel: String, _ care: Care = .own) throws -> Item { try r.home.item(rel, care: care) }
        let all = try #require(await git.report(try item("all")))
        #expect(all.states.map(\.name) == ["one", "two", "t"] && all.text().hasPrefix("Holds 3 repositories: not everything is saved in one, two"))
        let plain = try item("plain"), cache = try item("all", .regen)
        #expect(await git.report(plain) == nil && !git.matters(cache))
        // A folder of a repository comes back from git when it is committed, and not when git ignores it.
        try r.home.file("all/two/art/a", 9); try r.commit("all/two"); try r.home.file("all/two/raw/b", 9)
        try Data("raw/\n".utf8).write(to: URL(fileURLWithPath: r.path("all/two/.git/info/exclude")))
        let art = await git.report(try item("all/two/art")), raw = await git.report(try item("all/two/raw"))
        #expect(art?.text() == "Part of the repository “two”: all committed" && raw?.risks() == ["git does not keep this"])
        #expect(git.root(of: r.path("all/two/raw/b")) == r.path("all/two") && git.root(of: r.path("plain")) == nil)
    }

    /// A repository from a stranger must not run anything by being looked at.
    @Test func nothingFromTheRepositoryIsStartedAndNothingInItIsChanged() async throws {
        let r = try Repos(), git = Git(places: r.places), p = r.path("p"), trap = r.path("trap"), run = r.path("run.sh")
        try r.make("p")
        try Data("#!/bin/sh\necho x >> '\(trap)'\ncat\n".utf8).write(to: URL(fileURLWithPath: run))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run)
        try r.home.file("p/.gitattributes", 0); try Data("* filter=bad\n".utf8).write(to: URL(fileURLWithPath: p + "/.gitattributes"))
        for (k, v) in [("core.fsmonitor", run), ("filter.bad.clean", run), ("filter.bad.process", run), ("filter.bad.required", "true"), ("core.sshCommand", run), ("core.hooksPath", r.home.places.home), ("core.pager", run)] { try r.git("p", "config", k, v) }
        try Data("same length".utf8).write(to: URL(fileURLWithPath: p + "/a.txt"))
        let index = try Data(contentsOf: URL(fileURLWithPath: p + "/.git/index"))
        let s = await git.state(p)
        #expect(s.trouble == nil && s.changed == 1 && !FileManager.default.fileExists(atPath: trap))
        #expect(try Data(contentsOf: URL(fileURLWithPath: p + "/.git/index")) == index)
        // The trap is a real one.
        _ = try? r.git("p", "status")
        #expect(FileManager.default.fileExists(atPath: trap))
        // Settings that point git at another folder prove nothing about this one.
        try r.make("q"); try r.git("q", "config", "core.worktree", p)
        #expect(await git.state(r.path("q")).trouble != nil)
    }

    /// Goes to a public server: `AHTI_NET=1 swift test --filter theServer`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AHTI_NET"] != nil)) func theServerIsAskedWithoutAnyKeys() async throws {
        let r = try Repos(), git = Git(places: r.places)
        try r.make("p"); try r.git("p", "remote", "add", "origin", "https://github.com/octocat/Hello-World.git")
        let there = await git.ask(await git.state(r.path("p")))
        #expect(there.server == .has(missing: 1) && there.remote == "github.com/octocat/Hello-World")
        try r.git("p", "remote", "set-url", "origin", "https://github.com/octocat/no-such-repository-here.git")
        #expect(await git.ask(await git.state(r.path("p"))).server == .gone)
        try r.git("p", "remote", "set-url", "origin", "https://localhost:1/x.git")
        #expect(await git.ask(await git.state(r.path("p"))).server == .silent)
    }

    @Test func addressesAreShownWithoutSecretsAndOnlyServersAreAsked() async throws {
        for a in ["https://me:token@github.com/acme/app.git", "git@github.com:acme/app.git", "ssh://git@github.com/acme/app"] { #expect(Git.name(a) == "github.com/acme/app" && Git.isServer(a)) }
        for a in ["ext::sh -c x", "/tmp/x.git", "file:///x", "-oProxyCommand=x@y:z", "a@-x:y", "http://x/y", "../x"] { #expect(!Git.isServer(a)) }
        var s = GitState(root: "/p")
        s.address = "ext::sh -c x"
        #expect(!s.canAsk)
        let r = try Repos()
        #expect(await Git(places: r.places).ask(s) == s)
        s.commits = true; s.remote = "x"; s.server = .gone
        #expect(s.risks() == ["the server does not have this repository or it is closed"])
        s.server = .has(missing: 2)
        #expect(s.risks() == ["2 commits are not on the server"])
        s.server = .has(missing: 0)
        #expect(s.risks().isEmpty && s.text().hasSuffix("The server confirms"))
        #expect(GitState.isSecret(".env.local") && GitState.isSecret("a.PEM") && !GitState.isSecret(".env.example"))
        #expect(await Git(places: Places(home: "/x", apps: "/y")).state("/x/p").trouble == "git not found, it cannot be checked")
    }
}

extension OnTheMainThread { @MainActor @Suite(.enabled(if: Repos.program != nil)) struct GitModelTests {
    @Test func beforeTheTrashThePersonHearsWhatWouldBeLost() async throws {
        let r = try Repos(), m = r.model
        try r.make("p"); try r.push("p")
        for n in ["clean", "dirty"] { try r.git("p", "worktree", "add", "-q", "../\(n)", "-b", n) }
        m.level.items = try ["clean", "dirty"].map { var it = try r.home.item($0, care: .own); it.bytes = 5_000_000_000; it.idle = 400; return it }
        let clean = m.level.items[0], dirty = m.level.items[1]
        m.toggle(clean); m.toggle(dirty)
        // It was clean when the map was read; the look right before the move counts.
        try r.home.file("dirty/new", 3)
        await m.sweep()
        #expect(m.warning == .init(lines: ["“dirty”: not committed: 1 new"], ids: [dirty.id]) && r.home.exists("clean/a.txt") && r.home.exists("dirty/new") && m.isIdle)
        m.unmarkRisky()
        #expect(m.level.marked.map(\.id) == [clean.id] && m.warning == nil)
        await m.sweep()
        #expect(!r.home.exists("clean") && r.home.exists("dirty") && m.note?.contains("git worktree prune in “p”") == true)
        // The way back brings a working worktree.
        await m.undo()
        #expect(try r.git("clean", "status", "--porcelain").isEmpty)
        m.toggle(m.level.items.first { $0.id == dirty.id }!)
        await m.sweep()
        #expect(m.warning?.ids == [dirty.id])
        await m.sweep(sure: true)
        #expect(!r.home.exists("dirty") && m.warning == nil)
    }

    @Test func theMapLearnsAboutGitAndTheAgentHearsIt() async throws {
        let r = try Repos(), m = r.model
        try r.make("p"); try r.git("p", "worktree", "add", "-q", "../w", "-b", "wave")
        try r.home.file("w/Cargo.toml", 5); try Data("target\n".utf8).write(to: URL(fileURLWithPath: r.path("w/.gitignore"))); try r.commit("w")
        try r.home.file("w/target/big", 210_000_000)
        await m.scan(); await m.learned()
        let build = try #require(m.level.items.first)
        #expect(m.level.items.count == 1 && build.care == .regen && m.homes[build.id]?.main == r.path("p") && m.asking == 0 && m.gitText(build) == nil)
        let sheet = Advisor.sheet(m.level.items, reports: m.reports, homes: m.homes, places: m.places, room: 9000)
        #expect(sheet.text.contains(#""project":"~/w: worktree of p, branch wave, all committed""#))
        await m.add([.init(path: r.path("w"), mark: true, advice: Advice(kind: .own, drop: false, why: "", by: "Codex", asked: true))])
        #expect(m.level.items.count == 1 && m.gitRisks(m.level.items[0]).isEmpty && m.gitText(m.level.items[0])?.hasPrefix("Worktree of “p”") == true)
        #expect(m.note?.contains("Not everything is saved") == false)
    }
} }
