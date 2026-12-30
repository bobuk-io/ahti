@testable import AhtiCore
import Foundation
import Testing

private let a = "0013c424-572d-473d-825f-0ac78c36469a", b = "1113c424-572d-473d-825f-0ac78c36469b"

/// The folders of AI agents on made-up trees of the real layout.
@Suite struct AgentsTests {
    @Test(arguments: [
        (".codex", ["sessions/2026/11/03/rollout-2026-11-03T1.jsonl", "sessions/rollout-2025-05-21-x.json", "archived_sessions/rollout-2026-10-01T1.jsonl", "logs_2.sqlite", "logs_2.sqlite-wal",
                    "cache/a", ".tmp/plugins/a", "auth.json", "config.toml", "state_5.sqlite", "memories/a", "worktrees/ab12/site/a"],
         ["Chats, November 2026", "Chats, May 2025", "Archived chats, October 2026", "Logs", "Temporary files", "Worktree site"]),
        (".claude", ["file-history/x/a", "plans/a.md", "debug/a", "shell-snapshots/a", "plugins/.trash/a", "plugins/cache/a", "settings.json", "skills/mine/SKILL.md", ".credentials.json", "history.jsonl"],
         ["File copies for undo", "Plans", "Logs", "Temporary files", "Removed skills and plugins"]),
        (".pi", ["agent/npm/node_modules/a", "agent/git/github.com/a", "agent/generated-images/a.png", "agent/cache/a", "agent/auth.json", "agent/skills/a"], ["Add-ons", "Pictures", "Cache"]),
        (".local/share/opencode", ["snapshot/x/a", "tool-output/a", "bin/gopls", "log/a.log", "opencode.db", "auth.json"], ["File copies for undo", "Long command output", "Language servers", "Logs"]),
        (".kimi-code", ["bin/rg", "logs/kimi-code.log", "credentials/x.json", "config.toml"], ["The tools rg and fd", "Logs"]),
        (".copilot", ["logs/a", "mcp-config.json", "session-store.db", "installed-plugins/a"], ["Logs"]),
        (".continue", ["index/index.sqlite", "logs/a", "config.yaml"], ["Code index", "Logs"]),
        ("Library/Application Support/Zed", ["external_agents/a", "languages/a", "node/a", "threads/threads.db", "extensions/a"], ["Agents", "Language servers", "Node.js, Prettier and Copilot"]),
        ("Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev", ["checkpoints/1/.git/a", "puppeteer/a", "cache/a", "settings/cline_mcp_settings.json", "state/taskHistory.json"],
         ["File copies for undo", "Browser for the agent", "Cache and code index"]),
    ] as [(String, [String], [String])])
    func anAgentIsShownByWhatItKeeps(_ rel: String, _ files: [String], _ names: [String]) throws {
        let h = try Home()
        for f in files { try h.file("\(rel)/\(f)", age: 90) }
        let got = try h.inside(rel)
        #expect(Set(got.items.map(\.name)) == Set(names))
        for it in got.items { #expect(h.remover.refuse(it) == nil, "\(it.path)") }
        #expect(got.items.allSatisfy { !$0.safe || $0.care == .regen } && got.rest != nil)
    }

    /// Settings, logins, memory and whatever the table does not know never leave, not even by path.
    @Test(arguments: [".claude/settings.json", ".claude/.credentials.json", ".claude/projects", ".claude/projects/-Users-me-app", ".claude/projects/-Users-me-app/memory", ".claude/plugins", ".claude/skills/mine",
                      ".claude/file-history/x", ".codex/auth.json", ".codex/config.toml", ".codex/state_5.sqlite", ".codex/thread_history_1.sqlite", ".codex/memories", ".codex/sessions", ".codex/packages",
                      ".gemini/google_accounts.json", ".gemini/antigravity-cli", ".gemini/antigravity-cli/antigravity-oauth-token", ".gemini/antigravity-cli/conversation_summaries.db", ".pi/agent", ".pi/agent/auth.json",
                      ".local/share/opencode/opencode.db", ".copilot/session-store.db", ".codeium/windsurf/memories", ".cursor/mcp.json", ".openclaw/credentials", ".claude-second/settings.json",
                      "Library/Application Support/Zed/threads"])
    func whatAnAgentCannotLiveWithoutStays(_ rel: String) { #expect(!Rules.mayRemove(rel)) }

    @Test func aSecondFolderOfClaudeIsKnownAndAStrangerIsNot() throws {
        #expect(Rules.title("/h/.claude-second") == "Claude Code, second" && Rules.title("/h/.claude") == "Claude Code")
        #expect(Rules.mayRemove(".claude-second/projects/-Users-me-app/\(a).jsonl"))
        #expect(Rules.home(".claude-mem", dir: true).care == .unknown && Rules.title("/h/.claude-mem") == ".claude-mem")
        // An own thing: never marked by the app itself.
        #expect(Rules.home(".codex", dir: true).care == .own)
    }

    @Test func conversationsStandByProjectAndLeaveTheMemory() throws {
        let h = try Home(), root = ".claude/projects"
        let coded = h.places.home.replacing(/[^A-Za-z0-9]/, with: "-")
        try h.file("GitHub/bobuk-io/Ahti/a")
        for (f, age) in [("\(a).jsonl", 90), ("\(a)/subagents/x.jsonl", 90), ("\(b).jsonl", 2), ("memory/MEMORY.md", 90)] { try h.file("\(root)/\(coded)-GitHub-bobuk-io-Ahti/\(f)", age: age) }
        try h.file("\(root)/\(coded)-GitHub-gone/\(a).jsonl", age: 200)
        let got = try h.inside(".claude")
        #expect(Set(got.items.map(\.name)) == ["Ahti", "Ahti, older than a month", "gone"])
        let past = try #require(got.items.first { $0.name == "Ahti, older than a month" })
        #expect(past.idle == 90 && past.what == "Chats about ~/GitHub/bobuk-io/Ahti" && past.parts.count == 2 && !past.safe)
        #expect(got.items.first { $0.name == "gone" }?.what == "Chats about the folder gone in ~/GitHub, which is gone")
        let r = h.remover.sweep([past]), dir = "\(root)/\(coded)-GitHub-bobuk-io-Ahti"
        #expect(r.moved.count == 1 && !h.exists("\(dir)/\(a).jsonl") && !h.exists("\(dir)/\(a)") && h.exists("\(dir)/\(b).jsonl") && h.exists("\(dir)/memory/MEMORY.md"))
        #expect(h.remover.restore(r.moved).back.count == 1 && h.exists("\(dir)/\(a)/subagents/x.jsonl"))
    }

    @Test func namesOfProjectsAreReadBack() throws {
        let h = try Home(), home = h.places.home, coded = home.replacing(/[^A-Za-z0-9]/, with: "-")
        for d in ["my-app/web", "my/app", ".config/x"] { try h.file("\(d)/a") }
        #expect(Agent.place("\(coded)-my-app-web", home: home).path == "~/my-app/web")
        #expect(Agent.place("--\(coded.dropFirst())-my-app--", home: home).found)
        #expect(Agent.place("\(coded)--config-x", home: home).path == "~/.config/x")
        #expect(Agent.place(coded, home: home).name == "Home folder")
        #expect(Agent.place("-private-tmp-x", home: home).name == "private-tmp-x")
        #expect(Agent.place((home + "/my/app").replacingOccurrences(of: "/", with: "%2F"), home: home).path == "~/my/app")
    }

    @Test func antigravityIsShownByMonth() throws {
        let h = try Home(), cli = ".gemini/antigravity-cli"
        for f in ["conversations/\(a).db", "conversations/\(a).db-wal", "brain/\(a)/plan.md", "antigravity-oauth-token", "conversation_summaries.db"] { try h.file("\(cli)/\(f)", age: 100) }
        try h.file("\(cli)/conversations/\(b).db", age: 0)
        let got = try h.inside(".gemini"), month = Agent.words(Agent.month(at: Int(Date.now.timeIntervalSince1970) - 100 * day))
        let it = try #require(got.items.first { $0.name == "agy: chats, \(month)" })
        #expect(it.parts.count == 2 && got.items.contains { $0.name == "agy: plans, reports and pictures, \(month)" } && got.items.count == 3)
        #expect(h.remover.sweep([it]).moved.count == 1 && h.exists("\(cli)/conversations/\(b).db") && h.exists("\(cli)/brain/\(a)/plan.md"))
    }

    @Test func monthsAreReadFromNames() {
        #expect(Agent.month("sessions/2026/11") == "2026-11" && Agent.month("archived_sessions/rollout-2025-05-21T1.jsonl") == "2025-05" && Agent.month("sessions/2026/99") == nil && Agent.month("tasks/1763000000000") == nil)
        #expect(Agent.words("2026-02") == "February 2026")
    }

    @Test func oldVersionsGoAndTheOneInUseStays() throws {
        let h = try Home(), v = ".local/share/claude/versions", fm = FileManager.default, home = h.places.home
        for n in ["2.1.9", "2.1.10", "2.1.11"] {
            try h.file("\(v)/bundles/\(n)@abc/claude.app/Contents/MacOS/claude", age: 40)
            try fm.createSymbolicLink(atPath: "\(home)/\(v)/\(n)", withDestinationPath: "bundles/\(n)@abc/claude.app/Contents/MacOS/claude")
        }
        try h.file("\(v)/2.0.1", age: 300)
        try fm.createDirectory(atPath: "\(home)/.local/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: "\(home)/.local/bin/claude", withDestinationPath: "\(home)/\(v)/2.1.10")
        let got = try h.inside(".local/share/claude")
        // 2.1.10 is in use, 2.1.11 has just come.
        #expect(Set(got.items.map(\.name)) == ["Claude Code 2.1.9", "Claude Code 2.0.1"] && got.items.allSatisfy { !$0.safe })
        let old = try #require(got.items.first { $0.name == "Claude Code 2.1.9" }), r = h.remover.sweep([old])
        #expect(r.moved.count == 1 && (try? fm.destinationOfSymbolicLink(atPath: "\(home)/\(v)/2.1.9")) == nil && !h.exists("\(v)/bundles/2.1.9@abc"))
        #expect(h.remover.restore(r.moved).back.count == 1 && h.exists("\(v)/2.1.9"))
        // Called by path, the version in use still does not go.
        #expect(h.remover.sweep([try h.item("\(v)/bundles/2.1.10@abc")]).refused.first?.why == "This version is in use")
    }

    @Test func piNamesItsVersionInAFile() throws {
        let h = try Home(), i = ".pi/agent/install"
        for n in ["1.9.0", "1.10.0", "1.11.0"] { try h.file("\(i)/releases/\(n)/pi", age: 40) }
        try h.text("\(i)/current-version", "1.10.0\n")
        #expect(try h.names(".pi") == ["pi 1.9.0"])
    }

    @Test func aLinkInPlaceOfAVersionIsNotFollowed() throws {
        let h = try Home(), v = ".local/share/cursor-agent/versions"
        for n in ["2026.01.01-a", "2026.02.01-b"] { try h.file("\(v)/\(n)/cursor-agent", age: 40) }
        let it = try #require(h.inside(".local/share/cursor-agent").items.first), path = "\(h.places.home)/\(v)/2026.01.01-a"
        #expect(it.name == "Cursor Agent 2026.01.01-a")
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: "2026.02.01-b")
        #expect(h.remover.sweep([it]).refused.first?.why == "This is a link now")
    }

    @Test func aConversationThatGoesOnStays() throws {
        let h = try Home()
        try h.file(".codex/sessions/2026/12/28/rollout-1.jsonl", age: 0)
        let it = try #require(h.inside(".codex").items.first)
        #expect(h.remover.sweep([it]).refused.first?.why.contains("less than an hour") == true)
        #expect(h.remover.sweep([try h.item(".codex", care: .own)]).refused.count == 1 && h.exists(".codex/sessions/2026/12/28/rollout-1.jsonl"))
    }

    @Test func whatAProgramHoldsOpenStays() throws {
        let h = try Home()
        let log = try h.file(".codex/logs_2.sqlite", age: 90)
        let it = try #require(h.inside(".codex").items.first)
        // Closed on exec: a program that another test starts meanwhile must not keep it open.
        let handle = FileHandle(fileDescriptor: open(log, O_RDONLY | O_CLOEXEC), closeOnDealloc: true)
        #expect(h.remover.sweep([it]).refused.first?.why.hasSuffix(" has it open, close it first") == true)
        try handle.close()
        #expect(h.remover.sweep([it]).moved.count == 1)
    }

    @Test func aWorktreeOfAnAgentIsAskedAboutInGit() throws {
        let h = try Home()
        try h.file(".codex/worktrees/ab12/site/a", age: 90)
        let it = try #require(h.inside(".codex").items.first)
        #expect(it.name == "Worktree site" && it.folder && !it.opens && it.parts.isEmpty && it.care == .own)
        #expect(Git(places: Places(home: h.places.home, apps: h.places.apps, git: "/usr/bin/git")).matters(it))
    }

    @Test func aFolderOfAnAgentIsOneThingOnTheMap() throws {
        let h = try Home()
        try h.file(".codex/sessions/2026/11/03/a", 210_000_000, age: 50); try h.file(".codex/generated_images/x/a.png", 210_000_000, age: 50)
        try h.file("Library/Application Support/Claude/vm_bundles/claudevm.bundle/rootfs.img", 210_000_000, age: 50)
        let got = scan(h.places, progress: Tally()).items
        let codex = try #require(got.first { $0.name == "Codex" })
        #expect(codex.opens && codex.care == .own && !codex.safe && !got.contains { $0.path.contains(".codex/") })
        #expect(try h.names(".codex") == ["Chats, November 2026", "Pictures, \(Agent.words(Agent.month(at: Int(Date.now.timeIntervalSince1970) - 50 * day)))"])
        #expect(Rules.home("Library/Application Support/Claude/vm_bundles", dir: true).care == .own)
    }
}
