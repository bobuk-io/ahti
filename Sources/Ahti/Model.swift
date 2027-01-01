import BobukCore
import AhtiCore
import AppKit
import BobukSystem
import Observation

/// One folder one has fallen into; the first level is the whole Mac.
struct Level {
    var folder: Item?
    var items: [Item]
    var restBytes: UInt64 = 0
    var restCount = 0
    var sealed: String?
    var tool: Tool?
    /// What the unlisted remainder is.
    var remainder: String?
    var closes: Inside.Program?
    /// The rule: at least this many bytes, untouched for at least this many days.
    var least: UInt64
    var rest: Int
    var scale: Scale
    /// The part of the map in view.
    var lens = Lens.whole
    /// What the person marked or unmarked; it wins over what the app proposes.
    var chosen: [Item.ID: Bool] = [:]
    /// Stands in the list wherever the corner is: the agent has put it there.
    var pinned: Set<Item.ID> = []
    /// Everything about the things is known, so the app may propose what to remove.
    var settled = true
    /// Builds that hold nothing but a build. The app marks no other one by itself.
    var cleared: Set<Item.ID> = []
    /// Whose the folders in containers are; one that is not here has not been asked about yet.
    var owners: [Item.ID: Owner] = [:]

    /// Inside a folder nothing is marked in advance: the parts of a cache may need each other.
    func isMarked(_ it: Item) -> Bool { !it.fixed && chosen[it.id] ?? (folder == nil && settled && it.safe && (!it.build || cleared.contains(it.id)) && isKept(it)) }
    /// Not left by a removed app: such a thing only the person marks, a cache too.
    private func isKept(_ it: Item) -> Bool {
        switch owners[it.id] { case .removed: false; case .app, .unclear: true; case nil: Rules.container(it.path) == nil }
    }
    /// The identifier of the removed app that has left this.
    func leftBy(_ it: Item) -> String? { if case .removed(let id) = owners[it.id] { id } else { nil } }
    /// The rule of the corner.
    func isInside(_ it: Item) -> Bool { it.bytes >= least && it.idle >= rest }
    func isListed(_ it: Item) -> Bool { isInside(it) || pinned.contains(it.id) }
    var listed: [Item] { items.filter(isListed) }
    var marked: [Item] { sealed == nil ? listed.filter(isMarked) : [] }
}

@MainActor @Observable final class Model {
    enum Busy: Equatable { case scan, look(String), sweep, restore, tool, ask, git, duplicates, application }
    /// What the window shows. What acts on the map, acts only while the map is there.
    enum Mode: CaseIterable { case map, duplicates, applications, processes }

    private(set) var mode = Mode.map

    private(set) var levels: [Level] = [Level(items: [], least: 1_000_000_000, rest: 183, scale: .whole)]
    private(set) var busy: Busy? { didSet { if !mayProbe { probe.stop() } } }
    /// Things whose clones are still to be asked about; nil when nothing is being learned.
    private(set) var learning: Int?
    @ObservationIgnored private var learner: Task<Void, Never>?
    /// The question about clones on its way. It gives way to everything the person asks for.
    @ObservationIgnored private var probe = Tally()
    private var mayProbe: Bool { busy == nil || busy == .ask }
    private(set) var count = Tally.Count()
    private(set) var closed = 0
    private(set) var free: UInt64 = 0
    /// What Docker says about its build cache; nil until it has answered.
    private(set) var docker: Docker.Reading?
    @ObservationIgnored private var dockerReader: Task<Void, Never>?
    private(set) var scanned = false
    /// Sweeps that can still be taken back, the last one at the end.
    private(set) var swept: [[Moved]] = []
    /// How far the removal or the return is.
    private(set) var work: Work?
    struct Work: Equatable { var name: String, done = 0, total: Int, bytes: UInt64 = 0, stopping = false }
    /// One sentence about the last action.
    var note: String? { didSet { isNoteAboutTrash = false } }
    /// The note tells of a move to the Trash or back; whoever writes such a note says so after it.
    private var isNoteAboutTrash = false
    /// Put Back stands beside the note of the apps only when the note is about the Trash: brew's has no way back,
    /// whatever else can still be taken back with Cmd-Z.
    var offersPutBack: Bool { isNoteAboutTrash && !swept.isEmpty && applications.selected == nil }
    /// Things waiting for the person's yes: their program has no way back.
    var asksTool = false
    /// The thing pointed at, shared by the map and the list.
    var selection: Item.ID?
    var showsList = true
    /// The chat about these things; set by the app.
    @ObservationIgnored var askAgent: (Item?) -> Void = { _ in }
    @ObservationIgnored var agentName: () -> String = { "Codex" }
    /// What the chat agent said about things, by thing; it outlives a new reading of the disk.
    private(set) var advice: [Item.ID: Advice] = [:]
    /// Added to the first map by path, each with the things that lie in it and gave way to it.
    private(set) var added: [String: [Item]] = [:]
    /// Named by path and still being measured.
    private(set) var adding = 0

    /// What git knows about the things that are, hold or lie in repositories.
    private(set) var reports: [Item.ID: GitReport] = [:]
    /// The repositories that builds and caches lie in, by thing; the agent hears about them.
    private(set) var homes: [Item.ID: GitState] = [:]
    /// Things git is still to be asked about.
    private(set) var asking = 0
    @ObservationIgnored private var asker: Task<Void, Never>?
    @ObservationIgnored private var asked: Set<Item.ID> = []
    /// Builds that have been looked into, whatever came out.
    private var checked: Set<Item.ID> = []
    /// What would be lost with the marked things; shown before anything moves.
    var warning: Warning?
    struct Warning: Equatable { var lines: [String], ids: Set<Item.ID>, builds = false }

    let places: Places
    let git: Git
    private let remover: Remover
    private let key: @Sendable () -> String
    private let mac: Mac
    /// The finished scans and what has changed between two of them.
    let history: WhatGrew
    /// Opens the window with it; set by the app.
    @ObservationIgnored var showGrowth: () -> Void = {}
    private var progress = Tally()

    /// The search for equal files and what the person has chosen there. It has nothing to do with the marks of the map,
    /// and nothing that goes to an agent, to Jev or into the history reads it.
    let duplicates = Duplicates()
    /// What the map had of the files that left from there, to put back exactly that.
    private var taken: [Item.ID: Taken] = [:]
    private struct Taken { var shown: [Item] }

    /// The list of apps and what the person has chosen there.
    let applications = ApplicationsState()
    private let apps: Applications
    @ObservationIgnored private var appReader: Task<Void, Never>?
    @ObservationIgnored private var appLooker: Task<Void, Never>?
    @ObservationIgnored private var appProbe = Tally()
    @ObservationIgnored private var uninstaller: Task<Result<Uninstalled, AppDoubt>, Never>?
    /// The longest that Homebrew may take; the tests are in a hurry.
    @ObservationIgnored var brewLimit: TimeInterval = 600
    /// Reads the disk for the first map; a test may hold it up.
    @ObservationIgnored var scanner: @Sendable (Places, Tally) -> Scan = { AhtiCore.scan($0, progress: $1) }

    /// What runs now. It has nothing to do with the disk, and nothing but its own table reads it.
    let processes: ProcessMonitor

    init(places: Places = .current, remover: Remover? = nil, key: @escaping @Sendable () -> String = JevKey.read, mac: Mac = .live, processes: ProcessMonitor? = nil) {
        self.places = places
        git = Git(places: places)
        self.remover = remover ?? Remover(places: places)
        self.key = key
        self.mac = mac
        history = WhatGrew(places: places)
        self.processes = processes ?? ProcessMonitor()
        apps = Applications(places: places, running: mac.running, copies: mac.copies)
    }
    func named(_ it: Item) -> Item { mac.named(it) }

    var level: Level { get { levels[levels.count - 1] } set { levels[levels.count - 1] = newValue } }
    var selected: Item? { level.items.first { $0.id == selection } }
    var isIdle: Bool { busy == nil }
    var isReading: Bool { switch busy { case .scan, .look: true; default: false } }
    /// The disk is being changed: the list shows how far it is.
    var isChanging: Bool { switch busy { case .sweep, .restore, .tool: true; default: false } }
    var unknown: [Item] { level.items.filter { Jev.wanted($0, places) } }
    /// What removing the marked things gives back; nil until it is counted for exactly these marks.
    /// Clones that lie in two of them count once, so it is not always a plain sum, and with a big cache it
    /// is too slow for the main thread.
    var markedFrees: UInt64? {
        let marked = level.marked
        if Item.areApart(marked) { return Item.frees(marked) }
        return counted?.key == key(of: marked, idle: true) ? counted?.frees : nil
    }
    private var counted: (key: FreesKey, frees: UInt64)?
    struct FreesKey: Equatable { var ids: [Item.ID], bytes: [UInt64], frees: [UInt64], tied: [Bool], level: Int, idle: Bool }
    var freesKey: FreesKey { key(of: level.marked, idle: isIdle) }
    private func key(of marked: [Item], idle: Bool) -> FreesKey {
        FreesKey(ids: marked.map(\.id), bytes: marked.map(\.bytes), frees: marked.map(\.frees), tied: marked.map(\.tied), level: levels.count, idle: idle)
    }
    func countFrees() async {
        let marked = level.marked, key = freesKey
        guard isIdle, !Item.areApart(marked), counted?.key != key else { return }
        let frees = await offMain { Item.frees(marked) }
        // The marks may have changed meanwhile.
        if !Task.isCancelled, key == freesKey { counted = (key, frees) }
    }
    /// What stands beside the button that removes.
    var summary: RemovalSummary {
        let marked = level.marked, paths = marked.map(\.path)
        let losses = marked.compactMap { it in reports[it.id].map { (it.id, $0.risks(beside: paths)) } }
        return RemovalSummary(marked: marked, listed: level.listed.count, frees: markedFrees, losses: Dictionary(losses) { a, _ in a },
                              unchecked: marked.count { $0.build && !checked.contains($0.id) },
                              leftovers: Set(marked.filter { level.leftBy($0) != nil }.map(\.id)), tool: level.tool)
    }
    var canSweep: Bool { isIdle && !level.marked.isEmpty }

    // MARK: Reading

    func scan() async {
        guard isIdle else { return }
        note = nil
        let places = places, scanner = scanner
        learner?.cancel()
        asker?.cancel()
        let paths = added.keys.sorted()
        guard let (seen, more) = await read(.scan, { progress in
            (scanner(places, progress), paths.compactMap { Named.thing($0, places, progress: progress, ties: false) })
        }) else { return learn() }
        let old = levels[0], found = seen.items
        levels = [Level(items: found.map(mac.named).map(advised), least: old.least, rest: old.rest, scale: .fitting(found, whole: true), lens: old.lens, chosen: old.chosen, pinned: old.pinned, settled: false)]
        added = [:]
        for it in more { _ = place(it) }
        (reports, homes, asked, checked) = ([:], [:], [], [])
        selection = nil
        closed = count.closed
        free = places.free
        scanned = true
        askDocker()
        learn()
        // Only a scan that has come to its end gets here.
        history.keep(seen)
    }

    /// Apart from the learning: a Docker that hangs holds up nothing else.
    private func askDocker() {
        dockerReader?.cancel()
        docker = nil
        guard let docker = places.docker else { return }
        dockerReader = Task {
            let progress = Tally()
            let got = await withTaskCancellationHandler { await offMain(.utility) { docker.measure(progress) } } onCancel: { progress.stop() }
            if !Task.isCancelled { know(got) }
        }
    }

    /// The build cache stands on the first map beside Docker's disk, and in the list: nothing tells how old it is.
    private func know(_ reading: Docker.Reading) {
        docker = reading
        let old = levels[0].items.first { $0.id == Docker.path }
        levels[0].items.removeAll { $0.id == Docker.path }
        guard let it = Docker.item(reading) else { return }
        levels[0].items = (levels[0].items + [advised(it)]).sorted { $0.bytes > $1.bytes }
        if old != nil { return }
        levels[0].pinned.insert(it.id)
        levels[0].scale = .fitting(levels[0].items, whole: true)
    }

    /// Learns the slow things while the map is already in use: last launches, the systems of the
    /// simulators, whether builds are only builds, whose containers these are, and clones. Only when all
    /// is known does the app mark anything by itself.
    private func learn() {
        guard !levels[0].settled else { return }
        learning = levels[0].items.count { !$0.tied }
        let before = learner
        before?.cancel()
        learner = Task {
            // Two at once would only wait for each other on the disk.
            await before?.value
            await learnAll()
        }
    }

    /// For the tests: waits until everything is known.
    func learned() async { await learner?.value; await asker?.value; await dockerReader?.value; await history.done() }

    private func learnAll() async {
        let items = levels[0].items
        async let more: Void = addSystems()
        async let builds: Void = checkBuilds()
        async let owners: Void = checkOwners()
        let dated = await offMain(.utility) {
            let now = Int(Date.now.timeIntervalSince1970)
            return items.map { var it = $0; it.askSpotlight(now: now); return it }
        }
        if Task.isCancelled { return }
        for d in dated { change(d.id) { $0.idle = d.idle; $0.by = d.by } }
        while !Task.isCancelled, let it = levels[0].items.first(where: { !$0.tied }) {
            learning = levels[0].items.count { !$0.tied }
            guard mayProbe else { try? await Task.sleep(for: .milliseconds(50)); continue }
            let probe = Tally()
            self.probe = probe
            let ties = await offMain(.utility) { Walker.ties(of: it.path, progress: probe) }
            if Task.isCancelled { return }
            // What was asked before a removal may be wrong after it.
            if probe.stopped { continue }
            change(it.id) { if let ties { $0.share(ties) } else { $0.tied = true } }
        }
        await more
        await builds
        await owners
        // Marks do not appear under the hand while something is being removed.
        while !Task.isCancelled, !isIdle { try? await Task.sleep(for: .milliseconds(50)) }
        if Task.isCancelled { return }
        levels[0].settled = true
        learning = nil
        askGit()
    }

    /// Finds out which containers on the first map have lost their app: once for each, and gives way to every action.
    private func checkOwners() async {
        let places = places
        while !Task.isCancelled {
            let left = levels[0].items.filter { levels[0].owners[$0.id] == nil && Rules.container($0.path) != nil }
            if left.isEmpty { return }
            guard mayProbe else { try? await Task.sleep(for: .milliseconds(50)); continue }
            let read = await offMain(.utility) { left.map { Owner.read($0.path, places) } }
            if Task.isCancelled { return }
            for (it, owner) in zip(left, read) { levels[0].owners[it.id] = mac.checked(owner) }
        }
    }
    /// What to say about a thing whose app is gone.
    func leftoverText(_ it: Item) -> String? {
        level.leftBy(it).map { L("The app \($0) is no longer on this Mac. Its settings and data may still be here.") }
    }

    // MARK: Git

    /// How many repositories are asked at the same time.
    private static let abreast = 4

    /// Looks whether the builds on the maps are only builds: once for each, all builds of a repository
    /// together, and gives way to every action.
    private func checkBuilds() async {
        while !Task.isCancelled {
            let left = levels.flatMap(\.items).filter { $0.build && !checked.contains($0.id) }
            if left.isEmpty { return }
            var groups = await git.byRepository(left)[...]
            while !groups.isEmpty, !Task.isCancelled {
                guard mayProbe else { try? await Task.sleep(for: .milliseconds(50)); continue }
                let got = await check(groups.prefix(Self.abreast))
                groups = groups.dropFirst(Self.abreast)
                // An answer that was cut off says nothing.
                if Task.isCancelled { return }
                // What was looked at before a move meanwhile is newer than this.
                for it in left where !checked.contains(it.id) { if let report = got[it.id] { take(report, of: it.id) } }
            }
        }
    }

    private func check(_ groups: ArraySlice<(root: String?, builds: [Item])>) async -> [Item.ID: GitReport] {
        let git = git
        return await withTaskGroup(of: [Item.ID: GitReport].self) { all in
            for g in groups { all.addTask { await git.check(g.builds, in: g.root) } }
            var out: [Item.ID: GitReport] = [:]
            for await got in all { out.merge(got) { a, _ in a } }
            return out
        }
    }

    private func take(_ report: GitReport, of id: Item.ID) {
        checked.insert(id)
        reports[id] = report.risks().isEmpty ? nil : keepServer(report, of: id)
        if reports[id] == nil { levels[0].cleared.insert(id) }
    }

    /// Looks into builds as they are now, not as the scan saw them.
    private func checkAgain(_ builds: [Item]) async {
        let now = await offMain { builds.map { it in var it = it; it.finds = Finds.read(it); return it } }
        var groups = await git.byRepository(now)[...]
        while !groups.isEmpty {
            let got = await check(groups.prefix(Self.abreast))
            groups = groups.dropFirst(Self.abreast)
            for it in now { if let report = got[it.id] { take(report, of: it.id) } }
        }
    }

    /// Asks git about everything on the maps that it has not been asked about, one by one, and gives way to every action.
    private func askGit() {
        let before = asker
        before?.cancel()
        asker = Task {
            await before?.value
            await checkOwners()
            await checkBuilds()
            var roots: [String: GitState] = [:]
            while !Task.isCancelled {
                let left = levels.flatMap(\.items).filter { $0.folder && !asked.contains($0.id) }
                guard let it = left.first else { break }
                asking = left.count
                guard mayProbe else { try? await Task.sleep(for: .milliseconds(50)); continue }
                if git.matters(it) {
                    let got = await git.report(it)
                    if Task.isCancelled { return }
                    reports[it.id] = got
                } else if let root = git.root(of: it.path) {
                    let got: GitState
                    if let known = roots[root] { got = known } else { got = await git.state(root) }
                    if Task.isCancelled { return }
                    roots[root] = got
                    homes[it.id] = got
                }
                asked.insert(it.id)
            }
            if !Task.isCancelled { asking = 0 }
        }
    }

    /// The folders that go together: a repository may go with its worktrees.
    private var going: [String] { level.marked.map(\.path) }
    func gitText(_ it: Item) -> String? { reports[it.id]?.text(beside: beside(it)) }
    func gitRisks(_ it: Item) -> [String] { reports[it.id]?.risks(beside: beside(it)) ?? [] }
    private func beside(_ it: Item) -> [String] { going + [it.path] }
    /// Names of the things that would take something with them; builds apart, for them it is not always git.
    func unsaved(_ items: [Item]) -> (projects: [String], builds: [String]) {
        let bad = items.filter { !gitRisks($0).isEmpty }
        return (bad.filter { !$0.build }.map(\.name), bad.filter(\.build).map(\.name))
    }

    /// Asks again, right before the move: what was saved a minute ago may have been changed since.
    private func lookAgain(_ items: [Item]) async -> Warning? {
        let all = items.filter { $0.build || git.matters($0) }
        guard !all.isEmpty else { return nil }
        busy = .git
        defer { busy = nil }
        var out = Warning(lines: [], ids: [])
        for it in all where !it.build { reports[it.id] = keepServer(await git.report(it), of: it.id) }
        await checkAgain(all.filter(\.build))
        let paths = items.map(\.path)
        for it in all {
            guard let risks = reports[it.id]?.risks(beside: paths), !risks.isEmpty else { continue }
            out.ids.insert(it.id)
            if it.build { out.builds = true }
            out.lines.append("\(L("“\(it.name)”")): \(risks.joined(separator: "; "))")
        }
        return out.ids.isEmpty ? nil : out
    }
    private func keepServer(_ new: GitReport?, of id: Item.ID) -> GitReport? {
        guard var new, let old = reports[id] else { return new }
        for i in new.states.indices { new.states[i].server = old.states.first { $0.root == new.states[i].root }?.server }
        return new
    }

    func canAskServer(_ it: Item) -> Bool { isIdle && reports[it.id]?.states.contains(where: \.canAsk) == true }
    /// On the person's click: does the server really have what is here?
    func askServer(_ it: Item) async {
        guard canAskServer(it), var report = reports[it.id] else { return }
        busy = .git
        note = nil
        for i in report.states.indices where report.states[i].canAsk { report.states[i] = await git.ask(report.states[i]) }
        reports[it.id] = report
        busy = nil
        note = "\(L("“\(it.name)”")). \(report.text(beside: beside(it)))."
    }

    /// The person's answer to the warning.
    func unmarkRisky() {
        for id in warning?.ids ?? [] { level.chosen[id] = false }
        warning = nil
    }

    private func addSystems() async {
        let places = places
        guard let system = await offMain(.utility, { AhtiCore.systems(places) }), !Task.isCancelled, !levels[0].items.contains(where: { $0.id == system.id }) else { return }
        levels[0].items = (levels[0].items + [advised(system)]).sorted { $0.bytes > $1.bytes }
        levels[0].scale = .fitting(levels[0].items, whole: true)
    }

    /// The thing on the first map, also when one is inside of it.
    private func change(_ id: Item.ID, _ how: (inout Item) -> Void) {
        for i in levels[0].items.indices where levels[0].items[i].id == id { how(&levels[0].items[i]) }
        for n in levels.indices.dropFirst() where levels[n].folder?.id == id { how(&levels[n].folder!) }
    }

    func enter(_ it: Item) async {
        guard isIdle, it.opens else { return }
        note = nil
        let places = places
        guard let got = await read(.look(it.name), { look(inside: it, places, progress: $0) }) else {
            if !progress.stopped { note = L("“\(it.name)” could not be opened.") }
            return
        }
        if let docker = got.docker { dockerReader?.cancel(); know(docker) }
        levels.append(level(it, got))
        selection = nil
        askGit()
    }

    private func level(_ it: Item, _ got: Inside) -> Level {
        var got = got
        got.items = got.items.map(mac.named).map(advised)
        let scale = Scale.fitting(got.items, whole: false)
        // What lies in the folder of a removed app was left by it as well.
        let owners = level.leftBy(it) == nil ? [:] : Dictionary(got.items.map { ($0.id, level.owners[it.id]!) }) { a, _ in a }
        // Docker's disk opens only to look; beside that it says what its build cache would give back.
        if Rules.isDockerDisk(it.path), let why = got.sealed, let docker { got.sealed = "\(why) \(Docker.text(docker))" }
        return Level(folder: it, items: got.items, restBytes: got.restBytes, restCount: got.restCount, sealed: got.sealed, tool: got.tool, remainder: got.rest, closes: got.closes,
                     least: UInt64(scale.low), rest: 0, scale: scale, owners: owners)
    }

    /// Back to the level with this number; the folder one came from stays selected.
    func up(to n: Int? = nil) {
        if mode != .map { return leave() }
        if isReading { return cancel() }
        let n = n ?? levels.count - 2
        guard isIdle, n >= 0, n < levels.count - 1 else { return }
        selection = levels[n + 1].folder?.id
        levels.removeSubrange((n + 1)...)
        note = nil
    }

    /// Stops the reading, or the removal after the thing that is on its way.
    func cancel() { progress.stop(); duplicates.stop(); uninstaller?.cancel(); work?.stopping = true }

    private func read<T: Sendable>(_ kind: Busy, _ work: @escaping @Sendable (Tally) -> T?) async -> T? {
        let progress = Tally()
        self.progress = progress
        count = .init()
        busy = kind
        let ticker = Task { while !Task.isCancelled { count = progress.count; try? await Task.sleep(for: .milliseconds(100)) } }
        let got = await offMain { work(progress) }
        ticker.cancel()
        count = progress.count
        busy = nil
        return progress.stopped ? nil : got
    }

    // MARK: Changing

    func toggle(_ it: Item) {
        guard level.sealed == nil, isIdle, !it.fixed else { return }
        level.chosen[it.id] = !level.isMarked(it)
    }

    /// `sure`: the person has read what would be lost.
    func sweep(sure: Bool = false) async {
        guard canSweep else { return }
        warning = nil
        if level.tool != nil { asksTool = true; return }
        if let app = level.closes, mac.runs(app.ids) { note = L("Close \(app.name) first."); return }
        let items = level.marked, remover = remover
        note = nil
        if !sure, let found = await lookAgain(items) { warning = found; return }
        busy = .sweep
        work = Work(name: "", total: items.count)
        var moved: [Moved] = [], refused: [Refused] = []
        // One by one, so that the map and the bar follow every step and one can stop between two.
        for it in items {
            work?.name = it.name
            // Said while it is still here: what will really come free.
            var it = it
            if !it.tied, case let path = it.path, let ties = await offMain(.userInitiated, { Walker.ties(of: path, progress: Tally()) }) { it.share(ties) }
            let one = it
            let got = await offMain { remover.sweep([one]) }
            for m in got.moved { drop(m.item); work?.bytes += m.item.bytes }
            for r in got.refused { level.chosen[r.item.id] = false }
            moved += got.moved
            refused += got.refused
            work?.done += 1
            if work?.stopping == true { break }
        }
        if !moved.isEmpty { swept.append(moved) }
        let gone = moved
        let frees = Words.frees(await offMain { Item.frees(gone.map(\.item)) }), bytes = Amount.size(moved.reduce(0) { $0 + $1.item.bytes })
        note = [moved.isEmpty ? nil : L("\(bytes) in the Trash. Emptying it frees \(frees)."), forgotten(moved.map(\.item)), Self.say(refused, L("Not removed"))].compactMap { $0 }.joined(separator: " ")
        work = nil
        busy = nil
    }

    /// Git remembers a worktree after its folder is gone, and the way back needs that.
    private func forgotten(_ gone: [Item]) -> String? {
        let mains = Set(gone.flatMap { reports[$0.id]?.states ?? [] }.compactMap(\.main)).filter { m in !gone.contains { m == $0.path || m.hasPrefix($0.path + "/") } }
        guard !mains.isEmpty else { return nil }
        return L("Then run git worktree prune in \(mains.sorted().map { L("“\(($0 as NSString).lastPathComponent)”") }.joined(separator: ", ")).")
    }

    func undo() async {
        guard canUndo, let last = swept.popLast() else { return }
        applications.question = nil
        let remover = remover
        note = nil
        busy = .restore
        work = Work(name: "", total: last.count)
        var refused: [Refused] = [], left = last
        for m in last.reversed() {
            work?.name = m.item.name
            let got = await offMain { remover.restore([m]) }
            for b in got.back { returned(b.item); work?.bytes += b.item.bytes }
            refused += got.refused
            left.removeLast()
            work?.done += 1
            if work?.stopping == true { break }
        }
        if !left.isEmpty { swept.append(left) }
        note = Self.say(refused, L("Not put back")) ?? (left.isEmpty ? L("Everything is back.") : L("Still in the Trash: \(left.count)."))
        isNoteAboutTrash = true
        work = nil
        busy = nil
        if mode == .applications { applications.report = nil; readApplications() }
    }

    // MARK: Modes

    /// Nothing changes the mode while something is being moved or searched. The processes need nothing of the disk, so the
    /// way to them and back to the map stays open while the disk is being read. A question about the map keeps it in sight.
    func canShow(_ new: Mode) -> Bool { warning == nil && !asksTool && (isIdle || isReading && (new == .map || new == .processes)) }
    func show(_ new: Mode) {
        guard canShow(new), new != mode else { return }
        note = nil
        applications.question = nil
        if mode == .applications { appReader?.cancel(); appProbe.stop() }
        mode = new
        processes.isChosen = new == .processes
        if new == .applications { readApplications() }
    }
    /// One step back, to the map at last; a running search is stopped first, and a question is answered with no.
    private func leave() {
        if busy == .duplicates { return cancel() }
        if applications.question != nil { return keepApplication() }
        show(.map)
    }

    /// The button and the key that remove act on what is on the screen. For an app they only ask.
    func removeMarked() async {
        switch mode {
        case .map: await sweep()
        case .duplicates: await sweepDuplicates()
        case .applications: await askToRemoveApplication()
        case .processes: break
        }
    }
    var canRemoveMarked: Bool {
        switch mode { case .map: canSweep; case .duplicates: canSweepDuplicates; case .applications: canRemoveApplication; case .processes: false }
    }

    /// Nothing moves from the processes, so nothing comes back behind them either.
    var canUndo: Bool { isIdle && !swept.isEmpty && mode != .processes }
    var canGoBack: Bool { mode != .map || levels.count > 1 }
    /// The disk for the map, the folders with apps for the apps. A search for duplicates starts only with its own button, and
    /// the processes are read again all the time.
    var canReadAgain: Bool { isIdle && (mode == .map || mode == .applications) }
    func readAgain() async {
        switch mode {
        case .map: await scan()
        case .duplicates, .processes: break
        case .applications: if isIdle, applications.question == nil { note = nil; readApplications(fresh: true) }
        }
    }
    /// What Finder is to show.
    var shownItem: Item? { switch mode { case .map: selected; case .duplicates, .processes: nil; case .applications: applications.selected?.item } }

    // MARK: Apps

    /// Reads the list again. Sizes and ways of removal come after it, one by one, and give way to every action. What is
    /// known about an app that has not changed stays, unless the person wants it `fresh`.
    func readApplications(fresh: Bool = false) {
        let before = appReader
        before?.cancel()
        appProbe.stop()
        let probe = Tally()
        appProbe = probe
        appReader = Task {
            await before?.value
            await learnApplications(probe, fresh: fresh)
        }
    }
    /// For the tests: waits until the list and the files of the chosen app are known.
    func applicationsRead() async { await appReader?.value; await appLooker?.value }

    private func learnApplications(_ probe: Tally, fresh: Bool) async {
        let apps = apps, state = applications
        let got = await offMain { apps.list() }
        if Task.isCancelled { return }
        state.take(got, fresh: fresh)
        if let app = state.selected, state.files == nil { findFiles(of: app) }
        func mayGoOn() async -> Bool {
            while !Task.isCancelled, !isIdle { try? await Task.sleep(for: .milliseconds(50)) }
            return !Task.isCancelled
        }
        for app in state.list where app.method == nil {
            guard await mayGoOn() else { return }
            let method = await offMain(.utility) { apps.method(of: app) }
            if Task.isCancelled { return }
            state.change(app.id) { $0.method = method }
        }
        for app in state.list where app.size == .asking {
            guard await mayGoOn() else { return }
            let bytes = await offMain(.utility) { apps.size(app.path, progress: probe) }
            if Task.isCancelled || probe.stopped { return }
            state.change(app.id) { $0.size = bytes.map { .known($0) } ?? .unknown }
        }
    }

    /// Nothing of the app is chosen in advance, whatever was chosen for another one.
    func choose(application id: InstalledApp.ID?) {
        guard isIdle, applications.question == nil, id != applications.selection else { return }
        applications.select(id)
        appLooker?.cancel()
        if let app = applications.selected { findFiles(of: app) }
    }
    private func findFiles(of app: InstalledApp) {
        let apps = apps, state = applications
        appLooker?.cancel()
        appLooker = Task {
            var files = await offMain { apps.files(of: app) }
            guard !Task.isCancelled, state.selection == app.id else { return }
            state.files = files
            // The one that is looked at does not wait for its turn in the list.
            if app.method == nil {
                let method = await offMain { apps.method(of: app) }
                if Task.isCancelled { return }
                state.change(app.id) { $0.method = method }
            }
            let sizes = files.found
            let (bytes, own) = await offMain { (sizes.map { apps.size($0.item.path, progress: Tally()) }, app.size == .asking ? apps.size(app.path, progress: Tally()) : nil) }
            guard !Task.isCancelled, state.selection == app.id else { return }
            if let own { state.change(app.id) { $0.size = .known(own) } }
            for (i, n) in bytes.enumerated() { files.found[i].size = n.map { .known($0) } ?? .unknown; files.found[i].item.bytes = n ?? 0; files.found[i].item.frees = n ?? 0 }
            state.files = files
        }
    }
    func toggle(_ kind: AppFiles.Kind) {
        guard isIdle, applications.question == nil, applications.offers(kind) else { return }
        applications.chosen.formSymmetricDifference([kind])
    }

    var canRemoveApplication: Bool {
        isIdle && mode == .applications && applications.question == nil && applications.files != nil && applications.selected?.method?.isKnown == true
    }
    /// Looks again and then asks, also after the person has closed the app. Moves nothing.
    func askToRemoveApplication() async {
        guard canRemoveApplication, let app = applications.selected, let method = app.method else { return }
        let apps = apps
        note = nil
        busy = .application
        let doubt = await offMain { apps.doubt(app, expects: method) }
        busy = nil
        applications.change(app.id) { if doubt == .runs { $0.runs = true } else if doubt == nil { $0.runs = false } }
        applications.doubt = doubt
        if case .why = doubt { readApplications(fresh: true) }
        guard doubt == nil else { return }
        switch method {
        case .trash: applications.question = .trash(app, applications.chosenFiles)
        case .homebrew(let install): applications.question = .homebrew(app, install)
        case .unknown, .refused: break
        }
    }
    /// The answer no, which is also the one that Return gives.
    func keepApplication() { applications.question = nil }

    /// The answer yes to exactly this question. A yes to the Trash is no yes to Homebrew, and the other way around.
    func removeApplication(_ question: ApplicationsState.Question) async {
        guard isIdle, mode == .applications, applications.question == question else { return }
        applications.question = nil
        applications.doubt = nil
        switch question {
        case .trash(let app, let files): await sweep(app, files)
        case .homebrew(let app, let install): await uninstall(app, install)
        }
        // An app that is still there is looked at from the start.
        readApplications(fresh: applications.selected != nil)
    }

    /// The app first: when it stays, all of it stays.
    private func sweep(_ app: InstalledApp, _ files: [AppFiles.File]) async {
        let apps = apps, remover = remover
        note = nil
        busy = .sweep
        work = Work(name: app.name, total: files.count + 1)
        var moved: [Moved] = [], stayed: [ApplicationsState.Report.Stayed] = []
        func went(_ m: Moved) { moved.append(m); left(m.item, comesBack: true); work?.done += 1; work?.bytes += m.item.bytes }
        switch await offMain(.userInitiated, { remover.sweep(app, by: apps) }) {
        case .failure(let doubt): applications.doubt = doubt
        case .success(let m):
            went(m)
            for file in files {
                work?.name = file.item.name
                if work?.stopping == true { stayed.append(.init(path: file.item.path, why: L("You stopped before it"))); continue }
                switch await offMain(.userInitiated, { remover.sweep(file, of: app, by: apps) }) {
                case .success(let m): went(m)
                case .failure(.runs): stayed.append(.init(path: file.item.path, why: L("The app is running again"))); work?.done += 1
                case .failure(.why(let why)): stayed.append(.init(path: file.item.path, why: why)); work?.done += 1
                }
            }
            swept.append(moved)
            applications.select(nil)
            applications.report = .init(name: app.name, moved: moved.map(\.item.path), stayed: stayed)
            let size = Amount.size(moved.reduce(0) { $0 + $1.item.bytes }), isKnown = app.size.bytes != nil && files.allSatisfy { $0.size.bytes != nil }
            note = isKnown ? L("\(size) in the Trash. The space comes free when you empty it.") : L("It is in the Trash. The space comes free when you empty it.")
            isNoteAboutTrash = true
        }
        work = nil
        busy = nil
    }

    private func uninstall(_ app: InstalledApp, _ install: HomebrewInstall) async {
        let apps = apps, remover = remover, limit = brewLimit
        note = nil
        busy = .tool
        work = Work(name: app.name, total: 1)
        let task = Task { await remover.uninstall(app, install, by: apps, limit: limit) }
        uninstaller = task
        switch await task.value {
        case .failure(let doubt): applications.doubt = doubt
        case .success(let got):
            if got.gone { left(app.item, comesBack: false); applications.select(nil) }
            note = got.text(app.name)
            free = places.free
        }
        uninstaller = nil
        work = nil
        busy = nil
    }

    /// What has gone leaves the map too, with all that the map knew inside of it.
    private func left(_ it: Item, comesBack: Bool) {
        func isInside(_ path: String) -> Bool { path == it.path || path.hasPrefix(it.path + "/") }
        if let n = levels.firstIndex(where: { $0.folder.map { isInside($0.path) } == true }) { levels.removeSubrange(n...) }
        let shown = levels.flatMap(\.items).filter { isInside($0.path) }
        if comesBack { taken[it.id] = Taken(shown: shown) }
        drop(it)
        for x in shown { for n in levels.indices { levels[n].items.removeAll { $0.id == x.id } }; if selection == x.id { selection = nil } }
    }

    // MARK: Equal files

    var canSweepDuplicates: Bool { isIdle && !duplicates.choice.marked.isEmpty }

    /// Only the button starts it. What was found before goes, with all marks.
    func findDuplicates() async {
        guard isIdle, let least = duplicates.least else { return }
        note = nil
        busy = .duplicates
        let progress = DuplicateProgress(), search = DuplicateSearch(places: places, git: git)
        let task = Task.detached { await search.run(least: least, progress: progress) }
        duplicates.begin { task.cancel(); progress.stop() }
        let ticker = Task { while !Task.isCancelled { duplicates.count = progress.count; try? await Task.sleep(for: .milliseconds(100)) } }
        let got = await task.value
        ticker.cancel()
        duplicates.finish(got, progress.count)
        if got == nil { note = L("Stopped. What was not compared to the end is not shown.") }
        busy = nil
    }

    func toggle(_ f: DuplicateFile) {
        guard isIdle else { return }
        if !duplicates.choice.toggle(f.id) { note = L("At least one file of a group stays.") }
    }
    func keep(_ rule: DuplicateChoice.Keep, in group: DuplicateGroup.ID? = nil) {
        guard isIdle else { return }
        var rule = rule, folder = ""
        if case .folder(let path) = rule {
            // The home folder may be behind a link, and the groups name it as the map does.
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path, home = URL(fileURLWithPath: places.home).resolvingSymlinksInPath().path
            let same = real == home || real.hasPrefix(home + "/") ? places.home + real.dropFirst(home.count) : path
            (rule, folder) = (.folder(same), (same as NSString).lastPathComponent)
        }
        let untouched = duplicates.choice.keep(rule, in: group)
        note = untouched == 0 ? nil : L("No file of these groups lies in “\(folder)”, so they stay as they were: \(untouched).")
    }
    func unmarkDuplicates(in group: DuplicateGroup.ID? = nil) { if isIdle { note = nil; duplicates.choice.clear(in: group) } }

    /// Every file is compared again with one that stays, right before it moves.
    func sweepDuplicates() async {
        guard canSweepDuplicates else { return }
        let jobs = duplicates.choice.jobs, remover = remover, search = DuplicateSearch(places: places, git: git), progress = DuplicateProgress()
        guard !jobs.isEmpty else { return }
        note = nil
        busy = .sweep
        work = Work(name: "", total: jobs.count)
        duplicates.stops { progress.stop() }
        duplicates.choice.forgetRefusals()
        var moved: [Moved] = [], bytes: UInt64 = 0, refused: [(name: String, why: String)] = []
        jobs: for (file, stay) in jobs {
            work?.name = file.name
            // One that did not pass a moment ago is no longer a copy to rely on.
            let sure = stay.filter { duplicates.choice.doubts[$0.id] == nil }
            switch await remover.sweep(file, keeping: sure, by: search, progress: progress) {
            case .stopped: break jobs
            case .moved(let m):
                taken[m.item.id] = Taken(shown: levels.lazy.flatMap(\.items).first { $0.id == m.item.path }.map { [$0] } ?? [])
                drop(m.item)
                duplicates.choice.moved(file.id)
                moved.append(m)
                bytes += file.bytes
                work?.bytes += file.bytes
            case .refused(let doubt):
                duplicates.choice.refused(file.id, doubt)
                refused.append((file.name, doubt.why))
            }
            work?.done += 1
            if work?.stopping == true { break }
        }
        if !moved.isEmpty { swept.append(moved) }
        let known = moved.map(\.item).filter(\.tied), frees = Reclaim(bytes: await offMain { Item.frees(known) }, unknown: moved.count - known.count)
        let size = Amount.size(bytes)
        let gone = moved.isEmpty ? nil : known.isEmpty ? L("\(size) in the Trash. How much emptying it frees is not known.") : L("\(size) in the Trash. Emptying it frees \(frees.text).")
        note = [gone, refused.first.map { "\(L("Not removed")): \($0.name). \($0.why)\(refused.count > 1 ? L(", and \(refused.count - 1) more") : "")." }].compactMap { $0 }.joined(separator: " ")
        work = nil
        busy = nil
    }

    /// What left from the groups or from the apps comes back to the map only as what stood there, and a file to its group.
    private func returned(_ it: Item) {
        guard let known = taken.removeValue(forKey: it.id) else { return putBack(it) }
        for n in levels.indices { shift(n, it) { $0.bytes += it.bytes; $0.frees += it.frees } }
        known.shown.forEach(stand)
        duplicates.choice.back(it.id)
    }

    /// After the person's yes.
    func cleanByTool() async {
        guard canSweep, let tool = level.tool, let folder = level.folder else { return }
        let places = places
        guard let program = tool.find(places, folder: folder.path) else { note = L("The program \(tool.name) was not found."); return }
        note = nil
        busy = .tool
        let marked = level.marked, orders = marked.compactMap(\.order), remover = remover
        let failure = await remover.clean(orders, in: folder.path, by: tool, program: program)
        busy = nil
        let got = await read(.look(folder.name), { look(inside: folder, places, progress: $0) })
        // Stopped or unreadable: say nothing about what has gone.
        guard let now = got else { note = failure ?? L("What is left could not be checked. Read the disk again."); return }
        if let docker = now.docker { return pruned(marked, of: folder, now, docker, failure) }
        // Believe the disk, not the answer.
        let left = marked.filter { it in now.tool == tool && now.items.contains { $0.id == it.id } }
        let gone = marked.filter { it in !left.contains { $0.id == it.id } }
        let frees = Words.frees(await offMain { Item.frees(gone) })
        var changed = folder
        changed.bytes = now.bytes
        let lens = level.lens
        level = level(changed, now)
        level.lens = lens
        for n in levels.indices.dropLast() {
            for i in levels[n].items.indices where levels[n].items[i].id == folder.id { levels[n].items[i].bytes = now.bytes; levels[n].items[i].share(now.ties) }
        }
        var said: [String] = []
        if !gone.isEmpty { said.append(L("Deleted: \(gone.count). Freed \(frees).")) }
        if let failure { said.append(failure.hasSuffix(".") ? failure : failure + ".") }
        else if let first = left.first { said.append(L("\(tool.name) did not remove: \(first.name)") + (left.count > 1 ? L(", and \(left.count - 1) more.") : ".")) }
        note = said.joined(separator: " ")
        free = places.free
    }

    /// The estimate after a prune is the outcome, whatever the program said.
    private func pruned(_ marked: [Item], of folder: Item, _ now: Inside, _ reading: Docker.Reading, _ failure: String?) {
        dockerReader?.cancel()
        know(reading)
        var folder = folder
        folder.bytes = now.bytes
        level = level(folder, now)
        free = places.free
        if let failure { note = failure.hasSuffix(".") ? failure : failure + "."; return }
        // Another Docker may have answered meanwhile, and its numbers say nothing about this one.
        guard case .success(let cache) = reading, marked.contains(where: { $0.order == cache.endpoint.order }) else { note = L("What is left of the build cache could not be checked. Read the disk again."); return }
        let before = marked.reduce(0) { $0 + $1.bytes }
        guard cache.bytes < before else { note = L("docker did not make the build cache smaller."); return }
        note = L("Build cache deleted: \(Words.frees(before - cache.bytes)) came free on Docker's disk.") + (cache.bytes == 0 ? "" : " " + L("Left: \(Amount.size(cache.bytes))."))
    }

    func askJev() async {
        guard isIdle, !unknown.isEmpty else { return }
        busy = .ask
        let asked = unknown, key = key, places = places
        do {
            let token = await offMain { key() }
            let got = try await Jev(key: token, places: places).ask(asked)
            let byID = Dictionary(got.map { ($0.id, $0) }) { a, _ in a }
            level.items = level.items.map { byID[$0.id] ?? $0 }
            let named = got.filter(\.jev).count
            note = named == 0 ? L("Jev does not know these folders.") : L("Jev knows \(named) of \(got.count). They are not marked by themselves.")
        } catch { note = (error as? Jev.Failure)?.text ?? L("Jev did not answer. Try again later.") }
        busy = nil
    }

    // MARK: Advice

    private func advised(_ it: Item) -> Item { advice[it.id].map { $0.name(it) } ?? it }

    /// The words of the agent go to the things, on every level where they stand.
    func take(_ new: [Item.ID: Advice]) {
        advice.merge(new) { $1 }
        for n in levels.indices { levels[n].items = levels[n].items.map { new[$0.id] == nil ? $0 : advised($0) } }
    }

    /// Puts things into the list and marks them or takes marks away, as the person told the agent to.
    /// Returns what has really changed; sealed folders and things that only open stay as they are.
    @discardableResult
    func choose(_ marks: [Item.ID: Bool], list: Set<Item.ID> = []) -> [Item] {
        var out: [Item] = []
        for n in levels.indices where levels[n].sealed == nil {
            for it in levels[n].items where !it.fixed {
                if list.contains(it.id) || marks[it.id] == true {
                    // Only what is asked for gets a mark, not everything that comes into the list.
                    if !levels[n].isListed(it), levels[n].chosen[it.id] == nil { levels[n].chosen[it.id] = false }
                    levels[n].pinned.insert(it.id)
                }
                guard let mark = marks[it.id] else { continue }
                levels[n].chosen[it.id] = mark
                out.append(it)
            }
        }
        return out
    }

    /// The thing on the first map that holds this path.
    func holder(of path: String) -> Item? { levels[0].items.first { path.hasPrefix($0.path + "/") } }
    func isOnMap(_ path: String) -> Bool { levels.contains { $0.items.contains { $0.id == path } } }

    /// Measures what was named by path and puts it on the first map, into the list. The map stays in use.
    func add(_ list: [Advisor.Answer.Addition]) async {
        guard !list.isEmpty else { return }
        adding += list.count
        var got: [Item] = [], missed: [String] = [], personal: [String] = []
        for a in list {
            let places = places
            let it = await offMain { Named.thing(a.path, places, progress: Tally()) }
            // A map that is being read or changed takes nothing new.
            while !isIdle { try? await Task.sleep(for: .milliseconds(50)) }
            adding -= 1
            // It may have gone to the Trash while waiting.
            var st = stat()
            guard let it, lstat(it.path, &st) == 0, st.st_ino == it.ino, place(it) else { missed.append((a.path as NSString).lastPathComponent); continue }
            take([it.id: a.advice])
            if it.build { await checkAgain([it]) } else {
                reports[it.id] = await git.report(it)
                asked.insert(it.id)
            }
            choose(a.mark ? [it.id: true] : [:], list: [it.id])
            got.append(it)
            if a.mark, it.care == .own { personal.append(it.name) }
        }
        let (unsaved, mixed) = unsaved(got)
        askGit()
        let size = Amount.size(got.reduce(0) { $0 + $1.bytes })
        note = [got.isEmpty ? nil : L("Added to the list: \(got.count), \(size)."), personal.isEmpty ? nil : L("Personal among the marked: \(personal.joined(separator: ", "))."),
                unsaved.isEmpty ? nil : L("Not everything is saved in git: \(unsaved.joined(separator: ", "))."),
                mixed.isEmpty ? nil : L("Not only a build: \(mixed.joined(separator: ", "))."),
                missed.isEmpty ? nil : L("Not added: \(missed.joined(separator: ", ")).")].compactMap { $0 }.joined(separator: " ")
    }

    /// One thing more on the first map. What lies in it gives way, so that nothing counts twice; a
    /// thing that lies in another one has no place there.
    private func place(_ it: Item) -> Bool {
        levels[0].pinned.insert(it.id)
        if levels[0].items.contains(where: { $0.id == it.id }) { return true }
        guard holder(of: it.path) == nil else { levels[0].pinned.remove(it.id); return false }
        let within = levels[0].items.filter { $0.path.hasPrefix(it.path + "/") }
        added[it.path] = within
        levels[0].items.removeAll { x in within.contains { $0.id == x.id } }
        if levels[0].chosen[it.id] == nil { levels[0].chosen[it.id] = false }
        levels[0].items = (levels[0].items + [advised(mac.named(it))]).sorted { $0.bytes > $1.bytes }
        levels[0].scale = .fitting(levels[0].items, whole: true)
        return true
    }

    /// Takes a pinned thing out of the list again; an added one leaves the map, and its parts come back.
    func unlist(_ it: Item) {
        guard isIdle else { return }
        level.pinned.remove(it.id)
        level.chosen[it.id] = nil
        guard levels.count == 1, let within = added.removeValue(forKey: it.path) else { return }
        level.items.removeAll { $0.id == it.id }
        level.items = (level.items + within).sorted { $0.bytes > $1.bytes }
        level.scale = .fitting(level.items, whole: true)
        if selection == it.id { selection = nil }
        // Its parts may have been away while the others were looked into.
        if level.settled { askGit() }
    }

    /// Listed things that the agent would let go and that are not marked yet. What the rules know as
    /// personal is not among them: that one marks by hand.
    var suggested: [Item] {
        guard level.sealed == nil else { return [] }
        return level.listed.filter { advice[$0.id]?.drop == true && $0.care != .own && !$0.fixed && !level.isMarked($0) }
    }
    /// The next or the previous thing of the list.
    func step(_ by: Int) {
        let ids = level.listed.map(\.id)
        guard !ids.isEmpty else { return }
        let now = selection.flatMap(ids.firstIndex)
        selection = ids[now.map { min(ids.count - 1, max(0, $0 + by)) } ?? (by > 0 ? 0 : ids.count - 1)]
    }
    func markSuggested() { suggested.forEach(toggle) }

    // MARK: The view

    func zoom(_ factor: Double, u: Double = 0.5, v: Double = 0.5) { level.lens.zoom(factor, u: u, v: v) }
    /// A thing chosen in the list comes into view.
    func showSelected() {
        guard let it = selected else { return }
        level.lens.show(level.scale.x(it.idle), level.scale.y(it.bytes))
    }

    /// A thing leaves its level and stops counting in every folder above it.
    private func drop(_ it: Item) {
        for n in levels.indices {
            levels[n].items.removeAll { $0.id == it.id }
            shift(n, it) { $0.bytes -= min($0.bytes, it.bytes); $0.frees -= min($0.frees, it.frees) }
        }
        if selection == it.id { selection = nil }
    }

    private func putBack(_ it: Item) {
        for n in levels.indices { shift(n, it) { $0.bytes += it.bytes; $0.frees += it.frees } }
        stand(it)
    }

    /// On every level where it belongs.
    private func stand(_ it: Item) {
        let parent = it.shownIn ?? (it.path as NSString).deletingLastPathComponent
        for n in levels.indices where !levels[n].items.contains(where: { $0.id == it.id }) {
            let home = n == 0 ? !levels[0].items.contains { it.path.hasPrefix($0.path + "/") } : levels[n].folder?.path == parent
            if home, it.bytes >= UInt64(levels[n].scale.low) || levels[n].pinned.contains(it.id) {
                levels[n].items.append(it)
                levels[n].items.sort { $0.bytes > $1.bytes }
            }
        }
    }

    private func shift(_ n: Int, _ it: Item, _ change: (inout Item) -> Void) {
        for i in levels[n].items.indices where it.path.hasPrefix(levels[n].items[i].path + "/") { change(&levels[n].items[i]) }
        if let f = levels[n].folder, it.path.hasPrefix(f.path + "/") { change(&levels[n].folder!) }
    }

    private static func say(_ list: [Refused], _ what: String) -> String? {
        guard let first = list.first else { return nil }
        return "\(what): \(first.item.name). \(first.why)\(list.count > 1 ? L(", and \(list.count - 1) more") : "")."
    }

    // MARK: Mac

    func reveal(_ it: Item) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: it.path)]) }
    func openAccess() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
}

enum JevKey {
    private static let item = KeychainItem(service: "io.bobuk.ahti", account: "typesafe")
    static var fromShell: String? { ProcessInfo.processInfo.environment["TYPESAFE_API_KEY"].flatMap { $0.isEmpty ? nil : $0 } }
    @Sendable static func read() -> String { fromShell ?? ((try? item.readString()) ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    static func save(_ key: String) throws { key.isEmpty ? try item.delete() : try item.write(key) }
}

/// What only a running Mac knows; the tests bring their own.
struct Mac: Sendable {
    var appName: @MainActor @Sendable (String) -> String?
    var runs: @MainActor @Sendable ([String]) -> Bool
    /// Whether an app with this identifier is on the Mac; nil when macOS gave no clear answer.
    var installed: @MainActor @Sendable (String) -> Bool? = { _ in nil }
    /// Everything that runs; nil when macOS gives no answer, and then no app goes.
    var running: @Sendable () -> [Running]? = { nil }
    /// The paths of all apps with this identifier; nil when macOS gives no clear answer.
    var copies: @Sendable (String) -> [String]? = { _ in nil }

    static let live = Mac(
        appName: { id in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } },
        runs: { ids in ids.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } },
        installed: { id in
            // NSWorkspace says nil both for "not there" and for a failure; this one tells them apart.
            var failure: Unmanaged<CFError>?
            if let urls = LSCopyApplicationURLsForBundleIdentifier(id as CFString, &failure)?.takeRetainedValue() { return CFArrayGetCount(urls) > 0 ? true : nil }
            guard let error = failure?.takeRetainedValue() else { return nil }
            return CFErrorGetDomain(error) as String == NSOSStatusErrorDomain && CFErrorGetCode(error) == Int(kLSApplicationNotFoundErr) ? false : nil
        },
        running: {
            // The files tell of helpers, and the workspace of apps that macOS has started from a made-up place.
            Running.files().map { $0 + NSWorkspace.shared.runningApplications.map { Running(path: $0.bundleURL?.path ?? "", id: $0.bundleIdentifier) } }
        },
        copies: { id in
            var failure: Unmanaged<CFError>?
            if let urls = LSCopyApplicationURLsForBundleIdentifier(id as CFString, &failure)?.takeRetainedValue() as? [URL] { return urls.map(\.path) }
            guard let error = failure?.takeRetainedValue() else { return nil }
            return CFErrorGetDomain(error) as String == NSOSStatusErrorDomain && CFErrorGetCode(error) == Int(kLSApplicationNotFoundErr) ? [] : nil
        })

    @MainActor func checked(_ owner: Owner) -> Owner { owner.checked(named: { appName($0) != nil }, installed: { installed($0) }, runs: { runs($0) }) }

    /// "com.spotify.client" is "Spotify" when that program is on this Mac.
    @MainActor func named(_ it: Item) -> Item {
        guard it.order == nil, it.parts.isEmpty, let name = Rules.bundleIDs(it.path).lazy.compactMap({ appName($0) }).first else { return it }
        var out = it
        out.name = name
        return out
    }
}
