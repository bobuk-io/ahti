import Darwin
import Foundation

/// The folders of AI agents: conversations, caches, old versions of the agent itself. Only what is
/// listed here can leave such a folder in parts; settings, logins, memory, skills, databases and
/// everything the table does not know stay out of reach. Checked against the documentation of each
/// agent or, where it has none, against its source or programs that read its files.
struct Agent: Sendable {
    /// What a part is for the person, and what its removal costs.
    enum Kind: Sendable { case talks, undo, pictures, made, cache, logs, addons, versions, trees }
    /// How the matches of one part become things.
    enum Sorting: Sendable {
        /// All of them are one thing.
        case whole
        /// Each is a thing.
        case each
        /// By month: from the name when it tells, else from the last change.
        case month
        /// By the project the folder above them is named after.
        case project
    }

    struct Part: Sendable {
        /// Paths below the folder of the agent; every step may hold `*` and `?`.
        var at: [String]
        var title: String
        var kind: Kind
        var by: Sorting
        /// What points at the version in use, below the home folder: a link, or a file with its number.
        var uses: [String] = []
        /// Where the names of versions lie as links to the versions themselves.
        var links: String?
    }

    var name: String
    /// Below the home folder; may hold `*`.
    var home: String
    var parts: [Part]
    /// The folder holds the program itself, not what it has gathered.
    var program = false

    // MARK: The table

    private static func talks(_ at: String..., by: Sorting = .month, title: String = "Разговоры") -> Part { Part(at: at, title: title, kind: .talks, by: by) }
    private static func part(_ kind: Kind, _ title: String, _ at: String..., by: Sorting = .whole) -> Part { Part(at: at, title: title, kind: kind, by: by) }
    private static func versions(_ title: String, _ at: String..., uses: [String] = [], links: String? = nil) -> Part {
        Part(at: at, title: title, kind: .versions, by: .each, uses: uses, links: links)
    }
    private static let uuid = "????????-????-????-????-????????????*"

    // code.claude.com/docs/en/claude-directory
    private static let claude = [
        talks("projects/*/\(uuid)", by: .project),
        part(.undo, "Копии файлов для отката", "file-history"),
        part(.made, "Планы", "plans"),
        part(.made, "Вставленный текст и вложения", "paste-cache", "uploads"),
        part(.addons, "Убранные навыки и плагины", "plugins/.trash", "skills/.trash"),
        part(.logs, "Журналы", "debug", "logs", "child-logs"),
        part(.cache, "Временное", "cache", "shell-snapshots", "image-cache", "todos", "statsig"),
    ]
    // developers.openai.com/codex: config-advanced, app/worktrees. `logs_2.sqlite` is a journal, not the history.
    private static let codex = [
        talks("sessions/*/*", "sessions/rollout-*"),
        talks("archived_sessions/rollout-*", title: "Архив разговоров"),
        part(.pictures, "Картинки", "generated_images/*", by: .month),
        part(.made, "Вложения", "attachments"),
        part(.trees, "Рабочее дерево", "worktrees/*/*", by: .each),
        versions("Codex", "packages/standalone/releases/*", uses: ["packages/standalone/current"]),
        versions("Служба Codex", "packages/app-server-daemon/releases/*", uses: ["packages/app-server-daemon/current"]),
        part(.logs, "Журналы", "log", "logs_*.sqlite*"),
        part(.cache, "Временное", "cache", ".tmp", "tmp", "shell_snapshots"),
    ]
    // geminicli.com/docs/cli/session-management, antigravity.google/docs/cli-conversations
    private static let gemini = [
        talks("antigravity-cli/conversations/*", title: "agy: разговоры"),
        part(.made, "agy: планы, отчёты и картинки", "antigravity-cli/brain/*", by: .month),
        part(.made, "agy: копии до сжатия", "antigravity-cli/conversations_precompact"),
        part(.logs, "agy: журналы", "antigravity-cli/log", "antigravity-cli/crashes"),
        talks("antigravity/conversations/*", title: "Antigravity: разговоры"),
        part(.made, "Antigravity: планы и отчёты", "antigravity/brain/*", by: .month),
        part(.made, "Antigravity: записи браузера", "antigravity/browser_recordings"),
        talks("tmp/*", title: "Gemini CLI: разговоры"),
        part(.undo, "Gemini CLI: копии файлов для отката", "history"),
    ]
    // The docs of @earendil-works/pi-coding-agent: sessions, packages. omp keeps its files the same way.
    private static let pi = [
        talks("agent/sessions/*/*", by: .project),
        part(.pictures, "Картинки", "agent/generated-images"),
        part(.addons, "Дополнения", "agent/npm", "agent/git"),
        versions("pi", "agent/install/releases/*", uses: ["agent/install/current-version"]),
        part(.cache, "Кэш", "agent/cache"),
    ]
    private static let openclaw = [talks("agents/*/sessions/*"), part(.logs, "Журналы", "logs")]
    private static let opencode = [
        part(.undo, "Копии файлов для отката", "snapshot"),
        part(.made, "Длинный вывод команд", "tool-output"),
        part(.trees, "Рабочее дерево", "worktree/*/*", by: .each),
        part(.addons, "Языковые серверы", "bin"),
        part(.logs, "Журналы", "log"),
    ]
    private static let vscode = [
        talks("tasks/*"),
        part(.undo, "Копии файлов для отката", "checkpoints"),
        part(.addons, "Браузер для агента", "puppeteer"),
        part(.cache, "Кэш и указатель кода", "cache", "vector"),
    ]

    static let all: [Agent] = [
        Agent(name: "Claude Code", home: ".claude", parts: claude),
        // `CLAUDE_CONFIG_DIR`: a second account. Other programs like the prefix too, see `strangers`.
        Agent(name: "Claude Code", home: ".claude-*", parts: claude),
        Agent(name: "Claude Code", home: ".local/share/claude", parts: [
            versions("Claude Code", "versions/[0-9]*", "versions/bundles/*", uses: ["~/.local/bin/claude"], links: "versions"),
        ], program: true),
        Agent(name: "Codex", home: ".codex", parts: codex),
        Agent(name: "Codex", home: ".codex-*", parts: codex),
        Agent(name: "Gemini и Antigravity", home: ".gemini", parts: gemini),
        Agent(name: "pi", home: ".pi", parts: pi),
        Agent(name: "omp", home: ".omp", parts: pi),
        // opencode.ai/docs/troubleshooting
        Agent(name: "OpenCode", home: ".local/share/opencode", parts: opencode),
        Agent(name: "MiMo Code", home: ".local/share/mimocode", parts: opencode),
        // docs.github.com: cli-config-dir-reference
        Agent(name: "GitHub Copilot CLI", home: ".copilot", parts: [
            talks("session-state/*"), versions("Copilot CLI", "pkg/universal/*"), part(.logs, "Журналы", "logs"),
        ]),
        Agent(name: "Cursor", home: ".cursor", parts: [
            talks("projects/*/agent-transcripts", by: .project), talks("chats/*/*", title: "Разговоры в терминале"),
            part(.trees, "Рабочее дерево", "worktrees/*/*", by: .each), part(.addons, "Расширения", "extensions"),
        ]),
        Agent(name: "Cursor Agent", home: ".local/share/cursor-agent", parts: [
            versions("Cursor Agent", "versions/*", uses: ["~/.local/bin/cursor-agent", "~/.local/bin/agent"]),
        ], program: true),
        // docs.windsurf.com: troubleshooting, cascade/memories
        Agent(name: "Windsurf, разговоры", home: ".codeium", parts: [
            talks("windsurf/cascade/*"), part(.made, "Черновики разговоров", "windsurf/implicit"),
        ]),
        Agent(name: "Windsurf, расширения", home: ".windsurf", parts: [part(.addons, "Расширения", "extensions")]),
        Agent(name: "Grok", home: ".grok", parts: [
            talks("sessions/*/*", by: .project), versions("Grok", "downloads/grok-*", uses: ["bin/grok", "bin/agent"]),
        ]),
        // kimi.com/code/docs: data-locations
        Agent(name: "Kimi Code", home: ".kimi-code", parts: [
            talks("sessions/*/*"), part(.trees, "Рабочее дерево", "worktrees/*/*", by: .each),
            part(.addons, "Утилиты rg и fd", "bin"), part(.logs, "Журналы", "logs"),
        ]),
        Agent(name: "Kimi CLI", home: ".kimi", parts: [talks("sessions/*/*"), part(.logs, "Журналы", "logs")]),
        Agent(name: "Qwen Code", home: ".qwen", parts: [talks("projects/*/chats", by: .project), part(.made, "Временное разговоров", "tmp/*", by: .month)]),
        Agent(name: "Factory Droid", home: ".factory", parts: [talks("sessions/*/*", "projects/*/*", by: .project), part(.logs, "Журналы", "logs")]),
        Agent(name: "Command Code", home: ".commandcode", parts: [talks("projects/*/*", by: .project)]),
        Agent(name: "Kiro", home: ".kiro", parts: [talks("sessions/*/*")]),
        Agent(name: "Mistral Vibe", home: ".vibe", parts: [talks("logs/session/*")]),
        Agent(name: "Amp", home: ".local/share/amp", parts: [talks("threads/*")]),
        Agent(name: "Goose", home: ".local/state/goose", parts: [part(.logs, "Журналы", "logs")]),
        Agent(name: "OpenHands", home: ".openhands", parts: [talks("conversations/*")]),
        Agent(name: "Continue", home: ".continue", parts: [talks("sessions/*"), part(.cache, "Указатель кода", "index"), part(.logs, "Журналы", "logs")]),
        Agent(name: "Cline", home: ".cline", parts: [talks("data/tasks/*", "data/sessions/*"), part(.cache, "Кэш", "data/cache")]),
        // crates/paths in the source of Zed
        Agent(name: "Zed", home: "Library/Application Support/Zed", parts: [
            part(.addons, "Агенты", "external_agents"), part(.addons, "Языковые серверы", "languages"), part(.addons, "Отладчики", "debug_adapters"),
            part(.addons, "Node.js, Prettier и Copilot", "node", "prettier", "copilot"), part(.addons, "Серверы для удалённой работы", "remote_servers"),
            part(.logs, "Журналы зависаний", "hang_traces"),
        ]),
    ] + [".openclaw", ".clawdbot", ".moltbot", ".moldbot"].map { Agent(name: "OpenClaw", home: $0, parts: openclaw) }
        + ["Code", "Code - Insiders", "VSCodium", "Cursor", "Windsurf"].flatMap { editor in
            [("saoudrizwan.claude-dev", "Cline"), ("rooveterinaryinc.roo-cline", "Roo Code"), ("kilocode.kilo-code", "Kilo Code")].map {
                Agent(name: "\($0.1) в \(editor == "Code" ? "VS Code" : editor)", home: "Library/Application Support/\(editor)/User/globalStorage/\($0.0)", parts: vscode)
            }
        }

    /// Folders of other programs that only look like a second folder of Claude Code or Codex.
    static let strangers: Set<String> = [".claude-mem", ".claude-code-router", ".claude-server-commander", ".claude-flow", ".claude-monitor", ".claude-squad", ".claude-worktrees", ".codex-worktrees"]

    // MARK: Rules

    private static func steps(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }
    private static func fits(_ names: ArraySlice<String>, _ pattern: [String]) -> Bool {
        // FNM_PERIOD: "*" is not a hidden file, unless the pattern says so.
        names.count == pattern.count && zip(names, pattern).allSatisfy { $0 == $1 || fnmatch($1, $0, FNM_PERIOD) == 0 }
    }

    /// Split once: the first scan asks about every folder near the top.
    private static let homes = all.map { ($0, steps($0.home)) }

    /// Whose folder it is or lies in, and the path below that folder.
    static func of(_ rel: String) -> (agent: Agent, home: String, below: ArraySlice<String>)? {
        let p = steps(rel)
        guard let top = p.first, top.hasPrefix(".") || top == "Library", !strangers.contains(top) else { return nil }
        for (a, home) in homes where p.count >= home.count {
            if fits(p[..<home.count], home) { return (a, p[..<home.count].joined(separator: "/"), p[home.count...]) }
        }
        return nil
    }

    func part(_ below: ArraySlice<String>) -> Part? { parts.first { $0.at.contains { Self.fits(below, Self.steps($0)) } } }

    /// Nil when no agent has to do with it.
    static func rule(_ rel: String) -> Rule? {
        guard let (a, _, below) = of(rel) else { return nil }
        if below.isEmpty { return a.whole }
        return a.part(below)?.kind.rule ?? Rules.hidden
    }

    /// The folder as a whole, for an agent that is no longer in use.
    var whole: Rule {
        program ? Rules.own("Программа \(name)", "Агент не запустится, пока вы не поставите его снова.", "terminal")
            : Rules.own("Папка агента", "Пропадут разговоры, настройки, память и вход. Внутри можно выбрать лишнее.", "bubble.left.and.text.bubble.right")
    }

    /// The name on the map: a second folder of the same agent says which one it is.
    static func title(_ path: String) -> String? {
        for a in all where !a.home.contains("*") && path.hasSuffix("/" + a.home) { return a.program ? "\(a.name), программа" : a.name }
        guard let last = steps(path).last, !strangers.contains(last) else { return nil }
        for a in all where a.home.hasSuffix("-*") && last.hasPrefix(a.home.dropLast()) { return "\(a.name), \(last.dropFirst(a.home.count - 1))" }
        return nil
    }
}

extension Agent.Kind {
    var rule: Rule {
        switch self {
        case .talks: Rules.own("Разговоры с агентом", "К ним нельзя будет вернуться.", "bubble.left.and.bubble.right")
        case .undo: Rules.own("История правок", "В старых разговорах нельзя будет откатить правки агента.", "arrow.uturn.backward")
        case .pictures: Rules.own("Картинки от агента", "Пропадут, если вы их никуда не скопировали.", "photo")
        case .made: Rules.own("Файлы из разговоров", "Пропадут, если вы их никуда не скопировали.", "doc.richtext")
        case .cache: Rules.regen("Кэш агента", "Создастся заново.", "folder")
        case .logs: Rules.regen("Журналы агента", "Старые записи больше не понадобятся.", "doc.text")
        case .addons: Rules.regen("Дополнения", "Скачаются заново.", "puzzlepiece.extension", quiet: true)
        case .versions: Rules.regen("Старая версия", "Новая уже стоит. Эту при нужде можно скачать снова.", "shippingbox", quiet: true)
        case .trees: Rules.own("Рабочее дерево git", "Пропадёт всё, что не сохранено в git.", "arrow.triangle.branch")
        }
    }
}

// MARK: What lies inside

extension Agent {
    /// Conversations older than this stand apart from the ones still in use.
    static let old = 30

    static func shelf(_ rel: String) -> Shelf? {
        guard let (a, root, below) = of(rel), below.isEmpty else { return nil }
        let depth = a.parts.flatMap(\.at).map { steps($0).count }.max() ?? 1
        return Shelf(holds: { $0 == rel }, depth: depth, rule: a.whole, rest: a.program ? "Версия в работе" : "Настройки, вход, память и базы") { big, path in
            let user = String(path.dropLast(root.count + 1))
            return a.parts.flatMap { a.things($0, big, path, user: user, now: Int(Date.now.timeIntervalSince1970)) }
        }
    }

    private typealias Match = (rel: String, big: Big)

    private static func matches(_ big: Big, _ pattern: ArraySlice<String>, _ rel: String = "") -> [Match] {
        guard let first = pattern.first else { return [(rel, big)] }
        return big.kids.filter { fits([$0.name], [first]) }.flatMap { matches($0, pattern.dropFirst(), rel.isEmpty ? $0.name : "\(rel)/\($0.name)") }
    }

    private func things(_ part: Part, _ big: Big, _ path: String, user: String, now: Int) -> [Shelf.Found] {
        let all = part.at.flatMap { Self.matches(big, Self.steps($0)[...]) }, rule = part.kind.rule
        if all.isEmpty { return [] }
        func groups(_ key: (Match) -> String) -> [(String, [Match])] { Dictionary(grouping: all, by: key).sorted { $0.key < $1.key } }
        switch part.by {
        case .whole: return [Shelf.Found(title: part.title, parts: all, rule: rule)]
        case .each where part.kind == .versions: return old(part, all, path, user: user)
        case .each:
            return all.filter(\.big.dir).map { m in Shelf.Found(title: "\(part.title) \(m.big.name)", parts: [m], rule: rule, folder: true) }
        case .month: return groups { Self.month($0.rel) ?? Self.month(at: $0.big.newest) }.map { Shelf.Found(title: "\(part.title), \(Self.words($0))", parts: $1, rule: rule) }
        case .project:
            return groups { Self.steps($0.rel).dropLast().last ?? "" }.flatMap { name, list -> [Shelf.Found] in
                let place = Self.place(name, home: user)
                var rule = rule
                rule.what = place.found ? "Разговоры о \(place.path)" : "Разговоры о папке \(place.name) в \(place.path), её там уже нет"
                // One conversation is a file and a folder beside it, so they are judged together.
                let ages = Dictionary(grouping: list) { $0.big.name.prefix { $0 != "." } }.values
                let past = ages.filter { days(now, $0.map(\.big.newest).max() ?? 0) >= Self.old }.flatMap { $0 }
                let live = ages.filter { days(now, $0.map(\.big.newest).max() ?? 0) < Self.old }.flatMap { $0 }
                if past.isEmpty || live.isEmpty { return [Shelf.Found(title: place.name, parts: list, rule: rule)] }
                return [Shelf.Found(title: place.name, parts: live, rule: rule), Shelf.Found(title: "\(place.name), старше месяца", parts: past, rule: rule)]
            }
        }
    }

    // MARK: Months

    /// "sessions/2026/11" and "rollout-2026-11-03T…" name their month themselves.
    static func month(_ rel: String) -> String? {
        rel.firstMatch(of: /(?:^|\/|rollout-)(20\d\d)[\/-](0[1-9]|1[0-2])(?!\d)/).map { "\($0.1)-\($0.2)" }
    }
    static func month(at time: Int) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date(timeIntervalSince1970: TimeInterval(time)))
        return "\(c.year ?? 0)-\((c.month ?? 1) < 10 ? "0" : "")\(c.month ?? 1)"
    }
    static func words(_ month: String) -> String {
        let names = ["январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"]
        guard let n = Int(month.suffix(2)), names.indices.contains(n - 1) else { return month }
        return "\(names[n - 1]) \(month.prefix(4))"
    }

    // MARK: Projects

    private static func plain(_ s: String) -> String { s.replacing(/[^A-Za-z0-9]/, with: "-") }

    /// Agents name the folder of a project after its path with every sign turned into "-", so the way
    /// back is found on the disk: "-Users-me-my-app" is "~/my-app" or "~/my/app", whichever is there.
    static func place(_ name: String, home: String) -> (name: String, path: String, found: Bool) {
        if name.contains("%2F"), let path = name.removingPercentEncoding {
            let short = path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
            let found = FileManager.default.fileExists(atPath: path)
            return ((path as NSString).lastPathComponent, found ? short : (short as NSString).deletingLastPathComponent, found)
        }
        var rest = plain(name)[...], top = plain(home)[...]
        while rest.first == "-" { rest.removeFirst() }
        while top.first == "-" { top.removeFirst() }
        // pi closes the name with "--".
        if name.hasPrefix("--"), rest.hasSuffix("--") { rest = rest.dropLast(2) }
        if rest == top { return ("Домашняя папка", "домашней папке", true) }
        guard rest.hasPrefix(top + "-") else { return (String(rest), String(rest), true) }
        rest = rest.dropFirst(top.count + 1)
        var looks = 400, last = (dir: home, rest: rest)
        func walk(_ dir: String, _ rest: Substring) -> String? {
            looks -= 1
            // As far as the way is still there.
            if rest.count < last.rest.count { last = (dir, rest) }
            guard looks > 0, let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
            let near = names.map { ($0, plain($0)) }.filter { rest == $0.1 || rest.hasPrefix($0.1 + "-") }.sorted { $0.1.count > $1.1.count }
            for (n, p) in near { if rest == p { return "\(dir)/\(n)" }; if let got = walk("\(dir)/\(n)", rest.dropFirst(p.count + 1)) { return got } }
            return nil
        }
        if let path = walk(home, rest) { return ((path as NSString).lastPathComponent, "~" + path.dropFirst(home.count), true) }
        return (String(last.rest), last.dir == home ? "~" : "~" + last.dir.dropFirst(home.count), false)
    }

    // MARK: Versions

    /// "2.1.354@b8afcb8ba871.c6846fa4" is the version 2.1.354.
    private static func version(_ name: String) -> String { String(name.prefix { $0 != "@" }) }

    /// Every version but the one in use and the newest, which an update may have just brought.
    private func old(_ part: Part, _ all: [Match], _ path: String, user: String) -> [Shelf.Found] {
        let found = Dictionary(grouping: all.filter { !$0.big.name.hasPrefix(".") && $0.big.name != "bundles" }) { Self.version($0.big.name) }
        let newest = found.keys.max { $0.compare($1, options: .numeric) == .orderedAscending }
        return found.filter { v, list in v != newest && !list.contains { inUse(part, "\(path)/\($0.rel)", agent: path, user: user) } }.map { v, list in
            var parts = list
            // The link goes first: without its version it would lead nowhere.
            var st = stat()
            if let links = part.links, lstat("\(path)/\(links)/\(v)", &st) == 0, st.st_mode & S_IFMT == S_IFLNK {
                let link = Big(v)
                (link.dir, link.link, link.dev, link.ino) = (false, true, st.st_dev, st.st_ino)
                parts.insert(("\(links)/\(v)", link), at: 0)
            }
            return Shelf.Found(title: "\(part.title) \(v.replacing(/^grok-|-(aarch64|x86_64)-apple-darwin$|-macos-(aarch64|arm64|x86_64)$/, with: ""))", parts: parts, rule: part.kind.rule)
        }
    }

    private func inUse(_ part: Part, _ path: String, agent: String, user: String) -> Bool {
        guard let real = canonical(path) else { return false }
        return part.uses.contains { u in
            let pointer = u.hasPrefix("~/") ? user + u.dropFirst(1) : "\(agent)/\(u)"
            var st = stat()
            guard lstat(pointer, &st) == 0 else { return false }
            if st.st_mode & S_IFMT == S_IFLNK { return canonical(pointer).map { $0 == real || $0.hasPrefix(real + "/") } ?? false }
            guard st.st_mode & S_IFMT == S_IFREG, st.st_size < 200, let text = try? String(contentsOfFile: pointer, encoding: .utf8) else { return false }
            return text.trimmingCharacters(in: .whitespacesAndNewlines) == (path as NSString).lastPathComponent
        }
    }

    // MARK: The last check

    /// A conversation that changed this recently is still going on.
    static let going = 3600

    /// Why a part of an agent's folder cannot go right now, or nil. Looks at the disk and at the open files.
    static func busy(_ path: String, _ places: Places, open: () -> [String: String]) -> String? {
        guard let rel = places.rel(path), let (a, root, below) = of(rel) else { return nil }
        let part = a.part(below)
        if let part, part.kind == .versions, a.inUse(part, path, agent: "\(places.home)/\(root)", user: places.home) { return "Эта версия сейчас в работе" }
        guard let real = canonical(path) else { return nil }
        if let who = open().first(where: { $0.key == real || $0.key.hasPrefix(real + "/") })?.value { return "Сейчас открыто программой \(who), сначала закройте её" }
        if below.isEmpty || part?.kind == .talks || part?.kind == .made {
            var st = stat()
            guard lstat(path, &st) == 0 else { return nil }
            let newest = st.st_mode & S_IFMT == S_IFDIR ? Walker(progress: Tally(), keep: .depth(0), ties: false).survey(path)?.newest ?? 0 : st.st_mtimespec.tv_sec
            if Int(Date.now.timeIntervalSince1970) - newest < going { return "Агент писал сюда меньше часа назад, разговор ещё идёт" }
        }
        return nil
    }

    private static func canonical(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
    private func canonical(_ path: String) -> String? { Self.canonical(path) }

    /// Files that programs of this person hold open, and the programs themselves, by path.
    static func openFiles() -> [String: String] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var out: [String: String] = [:]
        var text = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(max(0, n))) where pid > 0 {
            let length = Int(proc_pidpath(pid, &text, UInt32(text.count)))
            guard length > 0 else { continue }
            let program = String(decoding: text.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self), name = (program as NSString).lastPathComponent
            out[program] = name
            let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard size > 0 else { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
            let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.stride))
            for fd in fds.prefix(Int(max(0, got)) / MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { continue }
                let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                if !path.isEmpty { out[path] = name }
            }
        }
        return out
    }
}
