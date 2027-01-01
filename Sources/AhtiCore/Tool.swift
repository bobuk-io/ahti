import BobukCore
import Foundation

/// Stores whose parts only their own program may remove. There is no Trash and no way back here, so
/// the window asks first, and looks again afterwards: some of these programs report success anyway.
public enum Tool: String, Sendable, CaseIterable {
    case uv, uvTools, npm, ollama, huggingFace, simulators, systems, androidSDK, docker
    /// Uninstalls an app that Homebrew installed. It owns no folder on the map: only `Remover.uninstall` runs it.
    case brew

    public var name: String {
        switch self {
        case .uv, .uvTools: "uv"
        case .npm: "npm"
        case .ollama: "ollama"
        case .huggingFace: "hf"
        case .simulators, .systems: L("simctl from Xcode")
        case .androidSDK: "sdkmanager"
        case .docker: "docker"
        case .brew: "Homebrew"
        }
    }
    public var button: String {
        switch self {
        case .uv: L("Remove from the uv Cache…")
        case .uvTools: L("Delete Programs…")
        case .npm: L("Remove from the npm Cache…")
        case .ollama: L("Delete Models…")
        case .huggingFace: L("Remove from the Cache…")
        case .simulators: L("Delete Simulators…")
        case .systems: L("Delete Systems…")
        case .androidSDK: L("Delete from the Android SDK…")
        case .docker: L("Delete the Build Cache…")
        case .brew: L("Uninstall with Homebrew…")
        }
    }
    public func question(_ n: Int) -> String {
        switch self {
        case .uv: L(n, "Remove %@ package from the uv cache?|Remove %@ packages from the uv cache?")
        case .uvTools: L(n, "Delete %@ uv tool?|Delete %@ uv tools?")
        case .npm: L(n, "Remove %@ package from the npm cache?|Remove %@ packages from the npm cache?")
        case .ollama: L(n, "Delete %@ Ollama model?|Delete %@ Ollama models?")
        case .huggingFace: L(n, "Remove %@ item from the Hugging Face cache?|Remove %@ items from the Hugging Face cache?")
        case .simulators: L(n, "Delete %@ simulator?|Delete %@ simulators?")
        case .systems: L(n, "Delete %@ simulator system?|Delete %@ simulator systems?")
        case .androidSDK: L(n, "Delete %@ part of the Android SDK?|Delete %@ parts of the Android SDK?")
        case .docker: L("Delete the Docker build cache?")
        case .brew: L("Uninstall with Homebrew?")
        }
    }
    public var warning: String {
        let by = L("\(name) does this, past the Trash. It cannot be undone")
        return switch self {
        case .uv: L("\(by), but uv downloads the packages again. Ready environments usually stay as they are.")
        case .uvTools: L("\(by), but uv tool install brings the programs back.")
        case .npm: L("\(by), but npm downloads the packages again. Projects stay as they are.")
        case .ollama: L("\(by), but you can download the models again. Ollama must be running.")
        case .huggingFace: L("\(by), but the models download again.")
        case .simulators: L("\(by). The apps and data inside are lost.")
        case .systems: L("\(by), but Xcode downloads them again. Simulators with these systems stop working.")
        case .androidSDK: L("\(by), but Android Studio downloads everything again. Emulators on the deleted images stop working.")
        case .docker: L("\(by). All build cache that is not in use is deleted for good, and the next builds take longer. Images, containers and volumes stay.")
        case .brew: L("\(by): the app is deleted, and Ahti cannot put it back.")
        }
    }

    /// The tool for a folder, by what it holds.
    static func of(_ path: String, rel: String?) -> Tool? {
        let fm = FileManager.default
        if path == Runtimes.path { return .systems }
        if path == Docker.path { return .docker }
        if UvCache.isCache(path) { return .uv }
        if rel == ".local/share/uv/tools" { return .uvTools }
        if rel == ".npm/_cacache" { return .npm }
        if rel == ".ollama" || rel == ".ollama/models" { return .ollama }
        if rel == "Library/Developer/CoreSimulator/Devices" { return .simulators }
        if rel == "Library/Android/sdk" { return .androidSDK }
        if rel == ".cache/huggingface", fm.fileExists(atPath: "\(path)/hub/blobs") { return .huggingFace }
        return nil
    }

    /// Nothing that a command line could take for an option, and only what this tool can name.
    func names(_ order: String) -> Bool {
        switch self {
        case .uv, .uvTools: UvCache.normal(order) == order
        case .npm: order.wholeMatch(of: /(@[a-z0-9~][a-z0-9._~-]*\/)?[A-Za-z0-9~][A-Za-z0-9._~-]*/) != nil
        case .simulators, .systems: UUID(uuidString: order) != nil
        case .ollama: order.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\/:-]*/) != nil
        case .huggingFace: order.wholeMatch(of: /(model|dataset|space)\/[A-Za-z0-9][A-Za-z0-9._\/-]*/) != nil
        case .androidSDK: order.wholeMatch(of: /[a-z][a-z0-9-]*(;[A-Za-z0-9._-]+)*/) != nil
        case .docker: Docker.Endpoint(order: order) != nil
        case .brew: order.wholeMatch(of: /[a-z0-9][a-z0-9+._@-]*/) != nil
        }
    }

    /// Programs started from Finder do not see the PATH of the shell.
    public func find(_ places: Places, folder: String, env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let h = places.home
        let shell = (env["PATH"] ?? "").split(separator: ":").map(String.init), mise = "\(h)/.local/share/mise"
        var dirs = ["\(h)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"], list: [String] = [], file = ""
        switch self {
        case .uv, .uvTools:
            file = "uv"
            if let set = env["AHTI_UV"] { list.append(set) }
            dirs += ["\(h)/.cargo/bin", "\(mise)/installs/uv/latest/bin", "\(mise)/shims"]
        case .npm:
            file = "npm"
            if let set = env["AHTI_NPM"] { list.append(set) }
            let nvm = "\(h)/.nvm/versions/node"
            let versions = ((try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            dirs = ["\(mise)/installs/node/latest/bin"] + dirs + ["\(h)/.volta/bin"] + versions.map { "\(nvm)/\($0)/bin" }
        case .ollama: file = "ollama"
        case .huggingFace:
            file = "hf"
            if let set = env["AHTI_HF"] { list.append(set) }
            dirs.append("\(mise)/shims")
        case .simulators, .systems: return places.xcrun
        case .docker: return places.docker?.program
        // The folder is the prefix that owns the app, and no other brew will do.
        case .brew: return ["\(folder)/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        case .androidSDK:
            file = "sdkmanager"
            list.append("\(folder)/cmdline-tools/latest/bin/sdkmanager")
        }
        list += (dirs + shell).map { "\($0)/\(file)" }
        if self == .ollama { list.append("/Applications/Ollama.app/Contents/Resources/ollama") }
        return list.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func arguments(_ orders: [String], folder: String) -> [[String]] {
        let keys = self == .npm ? NpmCache.keys(of: Set(orders), folder) : []
        return switch self {
        case .uv: [["cache", "clean", "--no-config", "--color", "never", "--cache-dir", folder] + orders]
        case .uvTools: [["tool", "uninstall", "--no-config", "--color", "never"] + orders]
        case .npm:
            // A big package has hundreds of versions, and a command line has an end.
            stride(from: 0, to: keys.count, by: 500).map { ["cache", "clean", "--cache", (folder as NSString).deletingLastPathComponent] + keys[$0..<min($0 + 500, keys.count)] }
        case .ollama: [["rm"] + orders]
        case .huggingFace: [["cache", "rm"] + orders + ["--yes", "--cache-dir", "\(folder)/hub"]]
        case .simulators: [["simctl", "--set", folder, "delete"] + orders]
        case .systems: orders.map { ["simctl", "runtime", "delete", $0] }
        case .androidSDK: [["--sdk_root=\(folder)", "--uninstall"] + orders]
        case .docker: orders.compactMap(Docker.Endpoint.init(order:)).map { Docker.arguments(Docker.prune, at: $0) }
        case .brew: [["uninstall", "--cask"] + orders]
        }
    }

    /// What `Remover.uninstall` runs, for the person to read before the yes.
    public func command(_ install: HomebrewInstall) -> String { ([install.brew.path] + arguments([install.cask.name], folder: install.prefix.path).joined()).joined(separator: " ") }

    func environment(_ places: Places, program: String, folder: String, env: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        if self == .docker { return Docker.environment(places.home, program: program) }
        // Nothing of the person's shell, so no option of theirs adds to the command; and it removes this cask only,
        // not also what it takes for unused.
        if self == .brew {
            return ["HOME": places.home, "PATH": "\(folder)/bin:\(folder)/sbin:/usr/bin:/bin:/usr/sbin:/sbin", "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_AUTOREMOVE": "1",
                    "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_ANALYTICS": "1"]
        }
        var out = ["HOME": places.home, "PATH": "\((program as NSString).deletingLastPathComponent):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
        if self == .androidSDK {
            let java = [env["JAVA_HOME"], "/Applications/Android Studio.app/Contents/jbr/Contents/Home", "/opt/homebrew/opt/openjdk"].compactMap { $0 }
            out["JAVA_HOME"] = java.first { FileManager.default.fileExists(atPath: "\($0)/bin/java") }
        }
        if self == .uvTools { out["UV_TOOL_DIR"] = folder }
        if self == .ollama { out["OLLAMA_MODELS"] = folder.hasSuffix("/models") ? folder : "\(folder)/models"; out["OLLAMA_HOST"] = env["OLLAMA_HOST"] }
        return out
    }

    // MARK: Reading

    func look(_ item: Item, _ places: Places, _ tally: Tally, now: Int) -> Inside? {
        switch self {
        case .uv: UvCache.read(item, progress: tally, now: now)
        case .uvTools: programs(item, tally, now)
        case .npm: npm(item, tally, now)
        case .ollama: ollama(item, tally, now)
        case .huggingFace: hub(item, tally, now)
        case .simulators: devices(item, tally, now)
        case .systems: Runtimes.look(places, now: now)
        case .androidSDK: android(item, tally, now)
        case .docker: places.docker.map { Docker.inside($0.measure(tally)) }
        case .brew: nil
        }
    }

    private func thing(_ order: String, _ title: String, _ path: String, _ what: String, _ after: String, _ symbol: String, _ care: Care = .regen, bytes: UInt64, newest: Int, now: Int) -> Item {
        var it = Item(name: title, path: path, what: what, symbol: symbol, after: after, care: care, bytes: bytes)
        it.quiet = true
        it.newest = newest
        it.idle = days(now, newest)
        it.order = order
        return it
    }

    private func inside(_ big: Big, _ found: [Item], rest: String) -> Inside? {
        var out = Inside(bytes: big.bytes, ties: big.ties, tool: self)
        out.rest = rest
        out.keep(found)
        return out
    }

    private func programs(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        guard let big = Walker(progress: tally, keep: .depth(2)).survey(item.path) else { return nil }
        let found = big.kids.filter { names($0.name) && $0["uv-receipt.toml"] != nil }.map { k in
            var it = thing(k.name, k.name, "\(item.path)/\(k.name)", L("uv tool"), L("uv tool install brings it back."), "terminal", bytes: k.bytes, newest: k.newest, now: now)
            it.share(k.ties)
            return it
        }
        return found.isEmpty ? nil : inside(big, found, rest: L("Service files"))
    }

    private func npm(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        // content-v2/sha512/ab/cd/ef…
        guard let big = Walker(progress: tally, keep: .depth(5)).survey(item.path), let store = big["content-v2"] else { return nil }
        let files = Dictionary(store.below(4).map { ($0.rel, $0.big) }) { a, _ in a }
        var packages: [String: (files: [String: Big], newest: Int)] = [:]
        for e in NpmCache.entries(item.path) {
            guard let name = e.package, names(name) else { continue }
            packages[name, default: ([:], 0)].newest = max(packages[name]?.newest ?? 0, e.time)
            if let at = e.content, let file = files[at] { packages[name]!.files[at] = file }
        }
        let found = packages.map { name, p in
            var it = thing(name, name, item.path, L("npm package"), L("Downloads again when a project needs it."), "shippingbox", bytes: p.files.values.reduce(0) { $0 + $1.bytes }, newest: p.newest, now: now)
            it.share(p.files.values.reduce(into: Ties()) { $0.merge($1.ties) })
            it.quiet = false
            it.placed = false
            return it
        }
        return found.isEmpty ? nil : inside(big, found, rest: L("Index and service files"))
    }

    /// Models of Ollama are lists of layers, and models may share a layer.
    private func ollama(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        struct Manifest: Decodable { struct Layer: Decodable { var digest: String }; var config: Layer?; var layers: [Layer] }
        let base = item.path.hasSuffix("/models") ? item.path : "\(item.path)/models"
        guard let big = Walker(progress: tally, keep: .depth(3)).survey(item.path) else { return nil }
        let blobs = Dictionary(((base == item.path ? big : big["models"])?["blobs"]?.kids ?? []).map { ($0.name, $0) }) { a, _ in a }
        var models: [(name: String, path: String, blobs: [Big])] = []
        for rel in everything(below: "\(base)/manifests") {
            let p = rel.split(separator: "/").map(String.init), path = "\(base)/manifests/\(rel)"
            guard p.count == 4, let data = FileManager.default.contents(atPath: path), let m = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
            let owner = p[0] == "registry.ollama.ai" ? (p[1] == "library" ? "" : "\(p[1])/") : "\(p[0])/\(p[1])/"
            let layers = Set((m.layers + [m.config].compactMap { $0 }).map { $0.digest.replacingOccurrences(of: ":", with: "-") })
            models.append(("\(owner)\(p[2]):\(p[3])", path, layers.compactMap { blobs[$0] }))
        }
        if models.isEmpty { return nil }
        let uses = Dictionary(models.flatMap { $0.blobs.map { ($0.ino, UInt32(1)) } }, uniquingKeysWith: +)
        return inside(big, models.filter { names($0.name) }.map { m in
            var it = thing(m.name, m.name, m.path, L("Ollama model"), L("ollama pull downloads it again."), "cpu", bytes: m.blobs.reduce(0) { $0 + $1.bytes }, newest: m.blobs.map(\.newest).max() ?? 0, now: now)
            it.share(m.blobs.reduce(into: Ties()) { $0.add(shared: $1.bytes, id: $1.ino, by: uses[$1.ino] ?? 1) })
            return it
        }, rest: L("Unfinished downloads and service files"))
    }

    /// "models--openai--whisper-large" is "openai/whisper-large".
    static func repo(_ folder: String) -> (order: String, title: String)? {
        for (lead, kind) in [("models--", "model"), ("datasets--", "dataset"), ("spaces--", "space")] where folder.hasPrefix(lead) {
            let name = folder.dropFirst(lead.count).replacingOccurrences(of: "--", with: "/")
            return ("\(kind)/\(name)", name)
        }
        return nil
    }

    /// Newer versions of huggingface_hub keep big files in one store, and repositories only point to them.
    private func hub(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        guard let big = Walker(progress: tally, keep: .depth(4)).survey(item.path), let hub = big["hub"] else { return nil }
        let store = Dictionary((hub["blobs"]?.below(2) ?? []).filter { !$0.rel.hasSuffix(".refs") }.map { ($0.big.name, $0.big) }) { a, _ in a }
        let repos = hub.kids.compactMap { k -> (order: String, title: String, big: Big, shared: [Big])? in
            guard let r = Self.repo(k.name) else { return nil }
            let folder = "\(item.path)/hub/\(k.name)/blobs"
            let links = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { try? FileManager.default.destinationOfSymbolicLink(atPath: "\(folder)/\($0)") }
            return (r.order, r.title, k, Set(links.map { ($0 as NSString).lastPathComponent }).compactMap { store[$0] })
        }
        if repos.isEmpty { return nil }
        let uses = Dictionary(repos.flatMap { $0.shared.map { ($0.ino, UInt32(1)) } }, uniquingKeysWith: +)
        return inside(big, repos.filter { names($0.order) }.map { r in
            var it = thing(r.order, r.title, "\(item.path)/hub/\(r.big.name)", r.order.hasPrefix("model/") ? L("Model") : L("Dataset"), L("Downloads again from Hugging Face."), "cpu",
                           bytes: r.big.bytes + r.shared.reduce(0) { $0 + $1.bytes }, newest: max(r.big.newest, r.shared.map(\.newest).max() ?? 0), now: now)
            it.share(r.shared.reduce(into: r.big.ties) { $0.add(shared: $1.bytes, id: $1.ino, by: uses[$1.ino] ?? 1) })
            return it
        }, rest: L("Shared and service files"))
    }

    private func devices(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        guard let big = Walker(progress: tally, keep: .children).survey(item.path) else { return nil }
        let found = big.kids.compactMap { k -> Item? in
            guard names(k.name), let d = NSDictionary(contentsOfFile: "\(item.path)/\(k.name)/device.plist") else { return nil }
            let system = (d["runtime"] as? String)?.components(separatedBy: "SimRuntime.").last.map(Self.system) ?? ""
            var it = thing(k.name, [d["name"] as? String ?? L("Simulator"), system].filter { !$0.isEmpty }.joined(separator: ", "), "\(item.path)/\(k.name)",
                           L("Simulator"), L("The apps and data inside are lost. A new one is made in Xcode."), "iphone", bytes: k.bytes, newest: k.newest, now: now)
            it.share(k.ties)
            if let booted = d["lastBootedAt"] as? Date { it.idle = days(now, Int(booted.timeIntervalSince1970)); it.by = .opened }
            return it
        }
        return found.isEmpty ? nil : inside(big, found, rest: L("Service files"))
    }

    /// "iOS-26-3" is "iOS 26.3".
    static func system(_ id: String) -> String {
        let p = id.split(separator: "-")
        return p.count > 1 ? "\(p[0]) \(p.dropFirst().joined(separator: "."))" : id
    }

    private func android(_ item: Item, _ tally: Tally, _ now: Int) -> Inside? {
        guard let big = Walker(progress: tally, keep: .depth(5)).survey(item.path) else { return nil }
        var found: [Item] = []
        func walk(_ b: Big, _ path: String) {
            if b["package.xml"] != nil, let xml = try? String(contentsOfFile: "\(path)/package.xml", encoding: .utf8),
               let id = xml.firstMatch(of: /<localPackage[^>]*\spath="([^"]+)"/).map({ String($0.1) }), names(id) {
                var it = thing(id, Self.androidPart(id), path, id.hasPrefix("system-images") ? L("Emulator image") : L("Part of the Android SDK"), L("Downloads again in Android Studio."),
                               id.hasPrefix("system-images") ? "iphone.gen1" : "hammer", bytes: b.bytes, newest: b.newest, now: now)
                it.share(b.ties)
                found.append(it)
            } else { for k in b.kids where k.dir { walk(k, "\(path)/\(k.name)") } }
        }
        walk(big, item.path)
        return found.isEmpty ? nil : inside(big, found, rest: L("Service files"))
    }

    /// "system-images;android-34;google_apis;arm64-v8a" for people.
    static func androidPart(_ id: String) -> String {
        let p = id.split(separator: ";").map(String.init), api = p.count > 1 ? p[1].replacingOccurrences(of: "android-", with: "") : ""
        switch p[0] {
        case "system-images": return "Android API \(api), " + p.dropFirst(2).joined(separator: ", ").replacingOccurrences(of: "_", with: " ")
        case "platforms": return L("Platform API \(api)")
        case "sources": return L("Sources API \(api)")
        case "build-tools": return "Build Tools \(api)"
        case "ndk", "ndk-bundle": return "NDK \(api)"
        case "emulator": return L("Emulator program")
        default: return p.joined(separator: " ")
        }
    }
}

/// The systems of the simulators, several gigabytes each. They lie outside the home folder and belong
/// to macOS, so Xcode's own tool both lists and removes them.
enum Runtimes {
    static let path = "/Library/Developer/CoreSimulator"
    struct Runtime: Decodable { var identifier: String, version: String?, build: String?, sizeBytes: UInt64?, lastUsedAt: String?, deletable: Bool?, runtimeIdentifier: String? }

    static func list(_ places: Places) -> [Runtime] {
        guard let xcrun = places.xcrun else { return [] }
        let end = ChildProcess.runBlocking(ChildProcessRequest(executable: xcrun, arguments: ["simctl", "runtime", "list", "-j"], environment: ["HOME": places.home, "PATH": "/usr/bin:/bin"],
                                                               workingDirectory: "/", timeLimit: 20), cancel: ChildProcessCancel())
        guard case .exited(0) = end.end else { return [] }
        return ((try? JSONDecoder().decode([String: Runtime].self, from: end.stdout)) ?? [:]).values.filter { ($0.sizeBytes ?? 0) > 0 }
    }

    static func used(_ r: Runtime) -> Int? { r.lastUsedAt.flatMap { try? Date($0, strategy: .iso8601) }.map { Int($0.timeIntervalSince1970) } }

    static func item(_ places: Places, now: Int) -> Item? {
        let all = list(places)
        if all.isEmpty { return nil }
        var it = Item(name: L("Simulator systems"), path: path, what: L("iOS systems for Xcode"), symbol: "iphone", after: L("Open it to choose what is not needed."), care: .regen, bytes: all.reduce(0) { $0 + ($1.sizeBytes ?? 0) })
        it.quiet = true
        it.fixed = true
        it.opens = true
        it.folder = true
        if let last = all.compactMap(used).max() { it.idle = days(now, last); it.by = .opened }
        return it
    }

    static func look(_ places: Places, now: Int) -> Inside? {
        let all = list(places)
        var out = Inside(bytes: all.reduce(0) { $0 + ($1.sizeBytes ?? 0) }, tool: .systems)
        out.rest = L("Cannot be deleted")
        out.keep(all.filter { $0.deletable != false && Tool.systems.names($0.identifier) }.map { r in
            let kind = r.runtimeIdentifier?.components(separatedBy: "SimRuntime.").last.map(Tool.system)?.split(separator: " ").first.map(String.init) ?? L("System")
            var it = Item(name: "\(kind) \(r.version ?? r.build ?? "")", path: path, what: L("System for simulators"), symbol: "iphone", after: L("Xcode downloads it again."), care: .regen, bytes: r.sizeBytes ?? 0)
            it.quiet = true
            it.order = r.identifier
            it.placed = false
            if let last = used(r) { it.idle = days(now, last); it.by = .opened }
            return it
        })
        return out
    }
}

/// The index of npm's cache: which address each stored file came from. npm takes these addresses back
/// in `npm cache clean KEY` and removes the file together with its line.
enum NpmCache {
    struct Entry { var key: String, package: String?, content: String?, time: Int }
    private struct Line: Decodable { var key: String, integrity: String?, time: Double? }

    static func entries(_ cache: String) -> [Entry] {
        let root = "\(cache)/index-v5"
        var out: [String: Entry] = [:]
        for rel in everything(below: root) {
            guard rel.split(separator: "/").count == 3, let text = try? String(contentsOfFile: "\(root)/\(rel)", encoding: .utf8) else { continue }
            // Lines are only added, so the last one about a key is the truth; without a file it is a removal.
            for line in text.split(separator: "\n") {
                guard let tab = line.firstIndex(of: "\t"), let l = try? JSONDecoder().decode(Line.self, from: Data(line[line.index(after: tab)...].utf8)) else { continue }
                out[l.key] = l.integrity.map { Entry(key: l.key, package: package(l.key), content: content($0), time: Int((l.time ?? 0) / 1000)) }
            }
        }
        return Array(out.values)
    }

    static func keys(of packages: Set<String>, _ cache: String) -> [String] {
        entries(cache).filter { $0.package.map(packages.contains) == true }.map(\.key).sorted()
    }

    /// ".../@babel%2fcore" and ".../@babel/core/-/core-7.0.0.tgz" are "@babel/core".
    static func package(_ key: String) -> String? {
        let lead = "make-fetch-happen:request-cache:"
        guard key.hasPrefix(lead), let url = URLComponents(string: String(key.dropFirst(lead.count))), url.scheme?.hasPrefix("http") == true else { return nil }
        var p = url.path.components(separatedBy: "/-/")[0].split(separator: "/").map(String.init)
        if url.path.hasPrefix("/-/") { return nil }
        guard let last = p.popLast() else { return nil }
        if last.hasPrefix("@"), last.contains("/") { return last }
        return p.last?.hasPrefix("@") == true ? "\(p.last!)/\(last)" : last
    }

    /// Where the file lies: "sha512-<base64>" becomes "sha512/ab/cd/ef…".
    static func content(_ integrity: String) -> String? {
        guard let first = integrity.split(separator: " ").first, let dash = first.firstIndex(of: "-"), let data = Data(base64Encoded: String(first[first.index(after: dash)...])), data.count > 8 else { return nil }
        let hex = data.map { String(format: "%02x", $0) }.joined()
        return "\(first[..<dash])/\(hex.prefix(2))/\(hex.dropFirst(2).prefix(2))/\(hex.dropFirst(4))"
    }
}
