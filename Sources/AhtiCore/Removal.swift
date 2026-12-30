import BobukCore
import Foundation

public struct Moved: Sendable, Equatable {
    public var item: Item
    /// What was moved, and where it lies now.
    public var places: [Place]
    public struct Place: Sendable, Equatable { public var from: String, to: String }
}
public struct Refused: Sendable, Equatable {
    public var item: Item
    public var why: String
}

/// Moves things to the Trash and back. Nothing is ever deleted here.
public struct Remover: Sendable {
    let places: Places
    let trash: @Sendable (URL) throws -> URL
    /// Open files by path, with the program that holds them.
    let files: @Sendable () -> [String: String]

    public init(places: Places, trash: (@Sendable (URL) throws -> URL)? = nil, files: (@Sendable () -> [String: String])? = nil) {
        self.places = places
        self.files = files ?? { Agent.openFiles() }
        self.trash = trash ?? { url in
            var to: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &to)
            guard let to else { throw CocoaError(.fileWriteUnknown) }
            return to as URL
        }
    }

    /// The last check, right before the move: the same files as in the scan, not links, not reached
    /// through one, inside the folders the program works with. Nil means it may go.
    public func refuse(_ it: Item) -> String? {
        if it.order != nil { return L("Only its own program removes this") }
        if it.fixed { return L("Open it and choose inside") }
        for part in parts(it) { if let why = refuse(part) { return why } }
        return nil
    }

    private func parts(_ it: Item) -> [Item.Part] { it.parts.isEmpty ? [Item.Part(path: it.path, dev: it.dev, ino: it.ino)] : it.parts }

    private func refuse(_ it: Item.Part) -> String? {
        let parent = (it.path as NSString).deletingLastPathComponent
        if let rel = places.rel(it.path) {
            guard Rules.mayRemove(rel) else { return L("Ahti does not touch this folder") }
            if let up = places.rel(parent), let why = Rules.sealed(up) { return why }
        } else if parent != places.apps || Rules.application((it.path as NSString).lastPathComponent, top: false).how == .hide {
            return L("Ahti does not touch this folder")
        }
        var st = stat()
        guard lstat(it.path, &st) == 0 else { return L("No longer there") }
        if (st.st_mode & S_IFMT == S_IFLNK) != it.link { return it.link ? L("Changed since the disk was read") : L("This is a link now") }
        if st.st_ino != it.ino || st.st_dev != it.dev { return L("Changed since the disk was read") }
        let base = places.rel(it.path) == nil ? places.apps : places.home
        guard let realBase = real(base), let realParent = real(parent), realParent == realBase + parent.dropFirst(base.count) else { return L("The path leads through a link") }
        if it.path.hasSuffix(".avd"), lstat("\(it.path)/hardware-qemu.ini.lock", &st) == 0 { return L("The emulator is running, close it first") }
        return nil
    }

    /// Agents write while they run, often for days: what they hold open or have just written stays.
    private func busy(_ it: Item) -> String? {
        var open: [String: String]?
        for part in parts(it) {
            if let why = Agent.busy(part.path, places, open: { if open == nil { open = files() }; return open! }) { return why }
        }
        return nil
    }

    private func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// Blocks.
    public func sweep(_ items: [Item]) -> (moved: [Moved], refused: [Refused]) {
        var moved: [Moved] = [], refused: [Refused] = []
        for it in items {
            if let why = refuse(it) ?? busy(it) { refused.append(Refused(item: it, why: why)); continue }
            // A thing of several parts goes as a whole or stays as a whole.
            var gone: [Moved.Place] = []
            do {
                for part in parts(it) {
                    unlock(part.path)
                    gone.append(.init(from: part.path, to: try trash(URL(fileURLWithPath: part.path)).path))
                }
                moved.append(Moved(item: it, places: gone))
            } catch {
                for g in gone { _ = renamex_np(g.to, g.from, UInt32(RENAME_EXCL)) }
                refused.append(Refused(item: it, why: L("macOS did not allow it")))
            }
        }
        return (moved, refused)
    }

    // MARK: Equal files

    public enum DuplicateOutcome: Sendable {
        case moved(Moved), refused(DuplicateSearch.Doubt)
        /// The person stopped it before anything had moved.
        case stopped
    }

    /// One at a time in the whole app, whoever asks: else two calls could each take the copy that the other one leaves.
    private actor Line {
        private var last: Task<Void, Never>?
        func wait<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
            let before = last, mine = Task { await before?.value; return await work() }
            last = Task { _ = await mine.value }
            return await mine.value
        }
    }
    private static let line = Line()

    /// Moves one file after a new proof that it is equal to one of `kept` and that all of those are still there. What the
    /// caller believes counts for nothing: without another file on the disk that has the same contents nothing moves.
    ///
    /// Between the last look and the move there is a moment in which another program can still write to either file: macOS
    /// has no step that compares contents and moves a file in one. The file goes to the Trash as it is then, and comes back.
    public func sweep(_ file: DuplicateFile, keeping kept: [DuplicateFile], by search: DuplicateSearch, progress: DuplicateProgress = DuplicateProgress()) async -> DuplicateOutcome {
        await Self.line.wait {
            if progress.stopped { return .stopped }
            if let doubt = await search.prove(file, keeping: kept, progress: progress) { return doubt.isStop ? .stopped : .refused(doubt) }
            return await offMain {
                // As it shares its blocks now, not as it did at the time of the search.
                var file = file
                file.ties = search.ties(file)
                let got = sweep([file.item])
                return got.moved.first.map { .moved($0) } ?? .refused(.init(why: got.refused.first?.why ?? L("macOS did not allow it"), culprit: nil))
            }
        }
    }

    /// Puts things back. Never writes over anything that has appeared in the old place.
    public func restore(_ list: [Moved]) -> (back: [Moved], refused: [Refused]) {
        var back: [Moved] = [], refused: [Refused] = []
        for m in list {
            var st = stat()
            if m.places.contains(where: { lstat($0.from, &st) == 0 }) { refused.append(Refused(item: m.item, why: L("Its place is taken"))); continue }
            // RENAME_EXCL: the check and the move are one step.
            let all = m.places.filter { renamex_np($0.to, $0.from, UInt32(RENAME_EXCL)) != 0 }
            if all.isEmpty { back.append(m) } else { refused.append(Refused(item: m.item, why: L("Did not come back, still in the Trash"))) }
        }
        return (back, refused)
    }

    /// Go keeps its modules read-only, and macOS does not move a folder it may not write to.
    private func unlock(_ path: String) {
        guard let rel = places.rel(path), rel.hasPrefix("go/pkg/mod/") else { return }
        func open(_ p: String) {
            var st = stat()
            if lstat(p, &st) == 0, st.st_mode & S_IFMT == S_IFDIR { chmod(p, st.st_mode & 0o7777 | S_IWUSR) }
        }
        open(path)
        for sub in everything(below: path) { open("\(path)/\(sub)") }
    }

    /// Lets the program that owns the folder remove its things. There is no way back. Nil means it
    /// said that it worked; the caller looks again, because some say so anyway.
    public func clean(_ orders: [String], in folder: String, by tool: Tool, program: String) async -> String? {
        guard !orders.isEmpty, orders.allSatisfy(tool.names) else { return L("Strange name") }
        let rel = places.rel(folder)
        guard Tool.of(folder, rel: rel) == tool, [.systems, .docker].contains(tool) || rel.map(Rules.mayRemove) == true else { return L("Ahti does not touch this folder") }
        for arguments in tool.arguments(orders, folder: folder) {
            // The last thing before the program starts.
            if tool == .docker, let why = places.docker.map({ docker in orders.lazy.compactMap(docker.refuse).first }) ?? L("The program \(tool.name) was not found.") { return why }
            let end = await ChildProcess.run(ChildProcessRequest(executable: program, arguments: arguments, environment: tool.environment(places, program: program, folder: folder),
                                                                workingDirectory: "/", timeLimit: tool == .docker ? 1800 : 300))
            if case .exited(0) = end.end { continue }
            // docker first complains about how it was started, and says at the end what went wrong.
            if tool == .docker {
                guard case .exited = end.end, let last = end.stderrText.split(whereSeparator: \.isNewline).last else { return L("\(tool.name) failed") }
                return "\(tool.name): \(last.trimmingCharacters(in: .whitespaces))"
            }
            let said = (end.stderrText + "\n" + end.stdoutText).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            return said.isEmpty ? L("\(tool.name) failed") : "\(tool.name): \(said)"
        }
        return nil
    }
}

/// Paths below a folder; empty when it is not there.
func everything(below path: String) -> [String] {
    FileManager.default.enumerator(atPath: path)?.compactMap { $0 as? String } ?? []
}
