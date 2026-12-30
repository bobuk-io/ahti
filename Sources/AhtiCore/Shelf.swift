import Foundation

/// A folder of a known program, shown by what lies in it for a person: games, packages, versions,
/// worlds. The parts go to the Trash like everything else. Each shelf was checked against the
/// program's documentation or by taking a part away and letting the program fetch it again.
struct Shelf: Sendable {
    /// One thing on the shelf; `parts` are paths below the folder.
    struct Found {
        var title: String
        var parts: [(rel: String, big: Big)]
        var rule: Rule?
        /// When it was last used, if the program itself wrote that down.
        var used: Int?
        /// One plain folder that git may be asked about.
        var folder = false
    }

    var holds: @Sendable (_ rel: String) -> Bool
    /// How many folders deep the things lie.
    var depth: Int
    /// The rule for its things, unless a thing brings its own.
    var rule: Rule
    /// What the unlisted remainder is.
    var rest: String?
    /// Must not run while its files are moved.
    var closes: Inside.Program?
    var read: @Sendable (Big, _ path: String) -> [Found]

    static func of(_ rel: String) -> Shelf? { all.first { $0.holds(rel) } ?? Agent.shelf(rel) }

    static let all: [Shelf] = [
        steam, minecraft, video, lmStudio, huggingFace, cargo, cargoGit, go, bun, maven, gradle, homebrew, yarn, pods, dart,
        nodeModules, npx, yarnBerry, rustTarget, swiftBuild, swiftPM, rust, androidDevices, conda, archives, derived, vagrant, playwright,
    ] + versions.filter { !$0.holds(".rustup/toolchains") }

    // MARK: Games

    static let steam = Shelf(
        holds: { $0 == "Library/Application Support/Steam" }, depth: 3,
        rule: Rule(how: .unit, care: .app, what: L("Steam game"), after: L("Downloads again from Steam. Saves are usually in the cloud, but some old games keep them right here."), symbol: "gamecontroller"),
        rest: L("Steam itself"), closes: .init(id: "com.valvesoftware.steam", name: "Steam")
    ) { big, path in
        guard let apps = big["steamapps"], let common = apps["common"] else { return [] }
        return apps.kids.compactMap { file in
            guard file.name.hasPrefix("appmanifest_"), file.name.hasSuffix(".acf"),
                  let text = try? String(contentsOfFile: "\(path)/steamapps/\(file.name)", encoding: .utf8),
                  let folder = value("installdir", text), let game = common[folder] else { return nil }
            let id = file.name.dropFirst(12).dropLast(4)
            // Without its manifest Steam no longer takes the game for an installed one.
            var parts = [("steamapps/common/\(folder)", game), ("steamapps/\(file.name)", file)]
            if let shaders = apps["shadercache"]?[String(id)] { parts.append(("steamapps/shadercache/\(id)", shaders)) }
            return Found(title: value("name", text) ?? folder, parts: parts, used: value("LastPlayed", text).flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// `"key"   "value"` in the files of Valve.
    static func value(_ key: String, _ text: String) -> String? {
        guard let m = text.firstMatch(of: try! Regex("\"\(key)\"\\s+\"([^\"]*)\"", as: (Substring, Substring).self)) else { return nil }
        return String(m.1)
    }

    static let minecraft = Shelf(
        holds: { $0 == "Library/Application Support/minecraft" }, depth: 2,
        rule: Rules.regen(L("Minecraft files"), L("Minecraft downloads them again."), "gamecontroller"), rest: L("Settings and mods")
    ) { big, _ in
        let again = ["assets": L("Sounds and textures"), "libraries": L("Libraries"), "versions": L("Versions of the game"), "webcache2": L("Launcher cache"), "logs": L("Logs")]
        return big.kids.compactMap { k in again[k.name].map { Found(title: $0, parts: [(k.name, k)]) } }
            + (big["saves"]?.kids ?? []).filter(\.dir).map { Found(title: $0.name, parts: [("saves/\($0.name)", $0)], rule: Rules.own(L("Minecraft world"), L("The world is lost if there is no other copy."), "globe")) }
    }

    // MARK: Video

    static func isVideoLibrary(_ name: String) -> Bool { Rules.ends(name, [".fcpbundle", ".imovielibrary"]) }
    /// What Final Cut and iMovie make again; the originals and the projects lie beside.
    static let madeByVideoEditor: Set<String> = ["Render Files", "Transcoded Media"]

    static let video = Shelf(
        holds: { isVideoLibrary($0) }, depth: 2,
        rule: Rules.regen(L("Render files"), L("The program makes them again when you open the project."), "film"), rest: L("Originals and projects"),
        closes: .init(id: "com.apple.FinalCut", name: "Final Cut Pro", more: ["com.apple.iMovieApp", "com.apple.FinalCutTrial"])
    ) { big, _ in
        big.below(2).filter { madeByVideoEditor.contains($0.big.name) && $0.big.dir }.map { rel, b in
            let event = rel.split(separator: "/")[0]
            return b.name == "Render Files" ? Found(title: L("\(event): render files"), parts: [(rel, b)])
                : Found(title: L("\(event): copies for editing"), parts: [(rel, b)], rule: Rules.regen(L("Optimized and proxy media"), L("Made again from the originals."), "film"))
        }
    }

    // MARK: Models

    static let models = Rules.regen(L("Language model"), L("Downloads again."), "cpu", quiet: true)

    static let lmStudio = Shelf(holds: { [".lmstudio/models", ".cache/lm-studio/models"].contains($0) }, depth: 2, rule: models) { big, _ in
        big.below(2).filter(\.big.dir).map { Found(title: $0.rel, parts: [$0]) }
    }

    /// Only while every repository keeps its own files; with the shared store `Tool.huggingFace` steps in.
    static let huggingFace = Shelf(holds: { $0 == ".cache/huggingface" }, depth: 2, rule: models) { big, _ in
        (big["hub"]?.kids ?? []).compactMap { k in Tool.repo(k.name).map { Found(title: $0.title, parts: [("hub/\(k.name)", k)]) } }
            + (big["datasets"]?.kids ?? []).filter(\.dir).map { Found(title: $0.name.replacingOccurrences(of: "___", with: "/"), parts: [("datasets/\($0.name)", $0)], rule: Rules.regen(L("Prepared dataset"), L("Builds again."), "tablecells", quiet: true)) }
            + (big["xet"].map { [Found(title: L("Upload cache"), parts: [("xet", $0)], rule: Rules.regen(L("xet cache"), L("Made again when needed."), "folder"))] } ?? [])
    }

    // MARK: Packages

    /// "serde_json-1.0.140" is "serde_json".
    static func unversioned(_ name: String) -> String {
        name.firstMatch(of: /^(.+?)-v?\d+(\.|$)/).map { String($0.1) } ?? name
    }

    /// Everything with one name is one thing, whatever versions there are.
    static func grouped(_ list: [(rel: String, big: Big)], _ name: (String) -> String?) -> [Found] {
        var out: [String: Found] = [:]
        for part in list { if let n = name(part.rel) { out[n, default: Found(title: n, parts: [])].parts.append(part) } }
        return Array(out.values)
    }
    static func leaf(_ rel: String) -> String { String(rel.split(separator: "/").last ?? "") }

    static let cargo = Shelf(holds: { $0 == ".cargo/registry" }, depth: 3, rule: Rules.regen(L("Cargo package"), L("Downloads again with a build."), "shippingbox"), rest: L("Index")) { big, _ in
        grouped(big.below(3).filter { $0.rel.hasPrefix("cache/") || $0.rel.hasPrefix("src/") }.filter { !leaf($0.rel).hasPrefix(".") }) { rel in
            unversioned(leaf(rel).hasSuffix(".crate") ? String(leaf(rel).dropLast(6)) : leaf(rel))
        }
    }

    static let cargoGit = Shelf(holds: { $0 == ".cargo/git" }, depth: 2, rule: Rules.regen(L("Cargo package from git"), L("Downloads again with a build."), "shippingbox")) { big, _ in
        grouped(big.below(2).filter(\.big.dir)) { rel in leaf(rel).replacing(/-[0-9a-f]{16}$/, with: "") }
    }

    static let go = Shelf(holds: { $0 == "go/pkg/mod" }, depth: 9, rule: Rules.regen(L("Go module"), L("Go downloads it again when needed."), "shippingbox"), rest: L("Index")) { big, _ in
        var list: [(rel: String, big: Big)] = []
        func walk(_ b: Big, _ rel: String) {
            for k in b.kids where k.dir {
                let path = rel.isEmpty ? k.name : "\(rel)/\(k.name)"
                if path == "cache" { if let d = k["download"] { downloads(d, "cache/download") } }
                else if k.name.contains("@") { list.append((path, k)) } else { walk(k, path) }
            }
        }
        func downloads(_ b: Big, _ rel: String) {
            for k in b.kids where k.dir && k.name != "sumdb" { k.name == "@v" ? list.append(("\(rel)/@v", k)) : downloads(k, "\(rel)/\(k.name)") }
        }
        walk(big, "")
        return grouped(list) { rel in
            let path = rel.hasPrefix("cache/download/") ? String(rel.dropFirst(15).dropLast(3)) : rel.split(separator: "@").first.map(String.init) ?? rel
            // Go writes "!a" for "A".
            return path.replacing(/!([a-z])/) { $0.1.uppercased() }
        }
    }

    static let bun = Shelf(holds: { $0 == ".bun/install/cache" }, depth: 2, rule: Rules.regen(L("Bun package"), L("Bun downloads it again."), "shippingbox"), rest: L("Index")) { big, _ in
        let list = big.kids.flatMap { k in k.name.hasPrefix("@") && k.dir ? k.kids.map { ("\(k.name)/\($0.name)", $0) } : [(k.name, k)] }.filter(\.1.dir)
        return grouped(list) { rel in
            let from = rel.hasPrefix("@") ? rel.index(after: rel.startIndex) : rel.startIndex
            return rel[from...].firstIndex(of: "@").map { String(rel[..<$0]) } ?? rel
        }
    }

    static let maven = Shelf(holds: { $0 == ".m2/repository" }, depth: 12, rule: Rules.regen(L("Maven package"), L("Downloads again with a build. What you built and installed only here is lost."), "shippingbox", quiet: true)) { big, _ in
        var out: [Found] = []
        func walk(_ b: Big, _ rel: String) {
            // An artifact holds versions, and a version holds its description.
            if b.kids.contains(where: { v in v.dir && v.kids.contains { $0.name.hasSuffix(".pom") } }) {
                let p = rel.split(separator: "/")
                out.append(Found(title: "\(p.dropLast().joined(separator: ".")):\(p.last ?? "")", parts: [(rel, b)]))
            } else { for k in b.kids where k.dir { walk(k, rel.isEmpty ? k.name : "\(rel)/\(k.name)") } }
        }
        walk(big, "")
        return out
    }

    static let gradle = Shelf(holds: { $0 == ".gradle/caches" }, depth: 1, rule: Rules.regen(L("Gradle cache"), L("Made again. Better while no build runs."), "hammer")) { big, _ in
        big.kids.filter(\.dir).map { k in
            let title = k.name.first?.isNumber == true ? L("Gradle cache \(k.name)") : k.name.hasPrefix("modules-") ? L("Libraries of projects") : k.name.hasPrefix("build-cache") ? L("Build cache") : k.name
            return Found(title: title, parts: [(k.name, k)])
        }
    }

    static let homebrew = Shelf(holds: { $0 == "Library/Caches/Homebrew" }, depth: 2, rule: Rules.regen(L("Homebrew download"), L("Downloads again if needed. What is installed stays."), "shippingbox"), rest: L("Index")) { big, _ in
        grouped((big["downloads"]?.kids ?? []).filter { !$0.dir && !$0.name.hasSuffix(".incomplete") }.map { ("downloads/\($0.name)", $0) }) { rel in
            // "<sha256>--openssl@3-3.6.0.arm64_tahoe.bottle.tar.gz"
            let p = leaf(rel).components(separatedBy: "--")
            return p.count < 2 ? nil : unversioned(p[1].replacing(/\.(bottle_manifest\.json|dmg|zip|pkg|tar\.gz|json|jws\.json)$/, with: ""))
        }
    }

    static let yarn = Shelf(holds: { $0.hasPrefix("Library/Caches/Yarn/v") && $0.split(separator: "/").count == 4 }, depth: 1, rule: Rules.regen(L("Yarn package"), L("Yarn downloads it again."), "shippingbox")) { big, _ in
        grouped(big.kids.filter { $0.dir && $0.name.hasPrefix("npm-") }.map { ($0.name, $0) }) { unversioned(String($0.dropFirst(4))) }
    }

    static let pods = Shelf(holds: { $0 == "Library/Caches/CocoaPods/Pods" }, depth: 2, rule: Rules.regen(L("CocoaPods package"), L("Downloads again when you install."), "shippingbox")) { big, _ in
        grouped(big.below(2).filter(\.big.dir).filter { !$0.rel.hasPrefix("Specs/") }, leaf)
    }

    static let dart = Shelf(holds: { $0 == ".pub-cache" }, depth: 3, rule: Rules.regen(L("Dart package"), L("Downloads again."), "shippingbox"), rest: L("Index")) { big, _ in
        grouped(big.below(3).filter { $0.rel.hasPrefix("hosted/") && $0.big.dir && !leaf($0.rel).hasPrefix(".") }) { unversioned(leaf($0)) }
    }

    // MARK: Projects

    /// Only to look: a project without one of its packages does not build.
    static let nodeModules = Shelf(holds: { leaf($0) == "node_modules" }, depth: 2, rule: Rules.build(L("npm package"), L("Installing the packages of the project brings it back."), "shippingbox")) { big, _ in
        // pnpm keeps the files in ".pnpm" as "@scope+name@1.0.0", and everything else is links.
        if let pnpm = big[".pnpm"] {
            return grouped(pnpm.kids.filter { $0.dir && $0.name != "node_modules" }.map { (".pnpm/\($0.name)", $0) }) { rel in
                let name = leaf(rel), from = name.hasPrefix("@") ? name.index(after: name.startIndex) : name.startIndex
                return (name[from...].firstIndex(of: "@").map { String(name[..<$0]) } ?? name).replacingOccurrences(of: "+", with: "/")
            }
        }
        return big.kids.filter(\.dir).flatMap { k in
            k.name.hasPrefix("@") ? k.kids.filter(\.dir).map { Found(title: "\(k.name)/\($0.name)", parts: [("\(k.name)/\($0.name)", $0)]) } : [Found(title: k.name, parts: [(k.name, k)])]
        }
    }

    static let npx = Shelf(holds: { $0 == ".npm/_npx" }, depth: 1, rule: Rules.regen(L("npx program"), L("npx downloads it the next time it runs."), "terminal")) { big, path in
        struct Package: Decodable { struct Npx: Decodable { var packages: [String]? }; var _npx: Npx?; var dependencies: [String: String]? }
        return big.kids.filter(\.dir).map { k in
            let p = FileManager.default.contents(atPath: "\(path)/\(k.name)/package.json").flatMap { try? JSONDecoder().decode(Package.self, from: $0) }
            let names = p?._npx?.packages ?? p?.dependencies?.keys.sorted() ?? []
            return Found(title: names.isEmpty ? k.name : names.joined(separator: ", "), parts: [(k.name, k)])
        }
    }

    static let yarnBerry = Shelf(holds: { $0 == ".yarn/berry/cache" }, depth: 1, rule: Rules.regen(L("Yarn package"), L("Yarn downloads it again."), "shippingbox")) { big, _ in
        grouped(big.kids.filter { $0.name.hasSuffix(".zip") }.map { ($0.name, $0) }) { $0.firstMatch(of: /^(.+?)-(npm|patch|virtual|https)-/).map { String($0.1) } }
    }

    /// The parts of a build that a person can choose between. `rust` keeps a folder per profile, and
    /// one more level when it builds for another system.
    static let rustTarget = Shelf(holds: { leaf($0) == "target" }, depth: 3, rule: Rules.build(L("Rust build"), L("Builds again."), "hammer"), rest: L("Service files")) { big, _ in
        guard big["CACHEDIR.TAG"] != nil || big[".rustc_info.json"] != nil else { return [] }
        func profiles(_ b: Big, _ rel: String, _ system: String) -> [Found] {
            b.kids.filter { $0.dir && $0["deps"] != nil }.flatMap { k -> [Found] in
                let name = ["debug": L("Debug build"), "release": L("Release build")][k.name] ?? L("Build \(k.name)")
                // The incremental part is only for speed, so it can go alone.
                let quick = k.kids.filter { $0.name == "incremental" }, main = k.kids.filter { $0.name != "incremental" && !$0.name.hasPrefix(".cargo-") }
                return [Found(title: name + system, parts: main.map { ("\(rel)\(k.name)/\($0.name)", $0) }),
                        Found(title: L("\(name)\(system), incremental"), parts: quick.map { ("\(rel)\(k.name)/\($0.name)", $0) },
                              rule: Rules.build(L("Rust incremental cache"), L("The next build takes longer."), "hammer"))]
            }
        }
        let other = big.kids.filter { $0.dir && $0["deps"] == nil }
        return profiles(big, "", "") + other.flatMap { profiles($0, "\($0.name)/", L(" for \($0.name)")) }
            + other.filter { $0.name == "doc" || $0.name == "package" }.map { Found(title: $0.name == "doc" ? L("Documentation") : L("Packages for crates.io"), parts: [($0.name, $0)]) }
    }

    static let swiftBuild = Shelf(holds: { leaf($0) == ".build" }, depth: 2, rule: Rules.build(L("Swift build"), L("Builds again."), "hammer"), rest: L("Service files")) { big, _ in
        let names = ["debug": L("Debug build"), "release": L("Release build")]
        let builds = big.kids.filter(\.dir).flatMap { k in k.kids.filter { $0.dir && names[$0.name] != nil }.map { b in
            Found(title: names[b.name]! + (k.name.contains("-apple-macosx") ? "" : L(" for \(k.name)")), parts: [("\(k.name)/\(b.name)", b)])
        } }
        let again = Rules.build(L("Package sources"), L("SwiftPM downloads them again."), "shippingbox")
        return builds + [Found(title: L("Package sources"), parts: ["checkouts", "repositories"].compactMap { n in big[n].map { (n, $0) } }, rule: again),
                         Found(title: L("Downloaded libraries"), parts: ["artifacts"].compactMap { n in big[n].map { (n, $0) } }, rule: again)]
    }

    static let swiftPM = Shelf(holds: { $0 == "Library/Caches/org.swift.swiftpm" }, depth: 2, rule: Rules.regen(L("Swift package"), L("SwiftPM downloads it again."), "shippingbox"), rest: L("Index")) { big, _ in
        grouped(big.below(2).filter { $0.rel.hasPrefix("repositories/") && $0.big.dir }) { leaf($0).replacing(/-[0-9a-f]{8}$/, with: "") }
            + (big["artifacts"].map { [Found(title: L("Downloaded libraries"), parts: [("artifacts", $0)])] } ?? [])
    }

    static let rust = Shelf(holds: { $0 == ".rustup/toolchains" }, depth: 1, rule: Rules.version("Rust")) { big, _ in
        big.kids.filter(\.dir).map { Found(title: Rules.rust($0.name), parts: [($0.name, $0)]) }
    }

    // MARK: Devices and versions

    static let androidDevices = Shelf(
        holds: { $0 == ".android/avd" }, depth: 1,
        rule: Rules.own(L("Android emulator"), L("The apps and data inside are lost. A new emulator is made in Android Studio."), "iphone.gen1")
    ) { big, path in
        big.kids.filter { $0.dir && $0.name.hasSuffix(".avd") }.map { k in
            let name = String(k.name.dropLast(4)), config = (try? String(contentsOfFile: "\(path)/\(k.name)/config.ini", encoding: .utf8)) ?? ""
            func line(_ key: String) -> String? {
                config.split(whereSeparator: \.isNewline).first { $0.split(separator: "=").first?.trimmingCharacters(in: .whitespaces) == key }?
                    .split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) }
            }
            let api = line("image.sysdir.1")?.split(separator: "/").first { $0.hasPrefix("android-") }.map { ", Android API \($0.dropFirst(8))" } ?? ""
            var parts = [(k.name, k)]
            if let ini = big["\(name).ini"] { parts.append((ini.name, ini)) }
            return Found(title: (line("avd.ini.displayname") ?? name.replacingOccurrences(of: "_", with: " ")) + api, parts: parts)
        }
    }

    static let conda = Shelf(holds: { Rules.condaNames.contains($0) }, depth: 2, rule: Rules.own(L("conda environment"), L("It can be built again only if the list of its packages is saved."), "shippingbox"), rest: L("conda itself")) { big, _ in
        (big["envs"]?.kids ?? []).filter(\.dir).map { Found(title: $0.name, parts: [("envs/\($0.name)", $0)]) }
            + (big["pkgs"].map { [Found(title: L("Downloaded packages"), parts: [("pkgs", $0)], rule: Rules.regen(L("conda cache"), L("They download again. Ready environments stay."), "shippingbox"))] } ?? [])
    }

    static let archives = Shelf(holds: { $0 == "Library/Developer/Xcode/Archives" }, depth: 2, rule: Rules.own(L("App Store build"), L("Crash reports of this version can no longer be read."), "tray.full")) { big, _ in
        big.below(2).filter { $0.rel.hasSuffix(".xcarchive") }.map { Found(title: String(leaf($0.rel).dropLast(10)), parts: [$0]) }
    }

    static let derived = Shelf(holds: { $0 == "Library/Developer/Xcode/DerivedData" }, depth: 1, rule: Rules.build(L("Xcode build"), L("Xcode builds it again."), "hammer")) { big, _ in
        big.kids.filter(\.dir).map { Found(title: project($0.name), parts: [($0.name, $0)]) }
    }
    /// "Blog-aohkrqyrpgdjvadvirhdwlbhvyfj" is the project "Blog".
    static func project(_ name: String) -> String { name.replacing(/-[a-z]{28}$/, with: "") }

    static let vagrant = Shelf(holds: { $0 == ".vagrant.d/boxes" }, depth: 1, rule: Rules.regen(L("Vagrant box"), L("Vagrant downloads it again."), "desktopcomputer", quiet: true)) { big, _ in
        big.kids.filter(\.dir).map { Found(title: $0.name.replacingOccurrences(of: "-VAGRANTSLASH-", with: "/"), parts: [($0.name, $0)]) }
    }

    static let playwright = Shelf(holds: { $0 == "Library/Caches/ms-playwright" }, depth: 1, rule: Rules.regen(L("Browser for tests"), L("playwright install brings it back."), "globe", quiet: true)) { big, _ in
        big.kids.filter { $0.dir && !$0.name.hasPrefix(".") }.map { k in
            let p = k.name.split(separator: "-")
            return Found(title: p.count == 2 ? "\(p[0].replacingOccurrences(of: "_", with: " ").capitalized) \(p[1])" : k.name, parts: [(k.name, k)])
        }
    }

    /// Version managers: one folder is one version. `deep` ones have a folder per program first.
    static let versions: [Shelf] = Rules.versions.map { base, what in
        let deep = [".sdkman/candidates", ".asdf/installs", ".volta/tools/image", ".local/share/mise/installs", ".gradle/wrapper/dists"].contains(base)
        return Shelf(holds: { $0 == base }, depth: deep ? 2 : 1, rule: Rules.version(what)) { big, _ in
            if base == ".gradle/wrapper/dists" {
                return big.kids.filter(\.dir).map { Found(title: "Gradle \($0.name.replacing(/^gradle-|-(bin|all)$/, with: ""))", parts: [($0.name, $0)]) }
            }
            return big.below(deep ? 2 : 1).filter { $0.big.dir && !leaf($0.rel).hasPrefix(".") }.map { rel, b in
                let p = rel.split(separator: "/").map(String.init)
                return Found(title: deep ? "\(p[0]) \(p[1])" : what == "Node.js" ? "Node.js \(rel)" : rel, parts: [(rel, b)])
            }
        }
    }
}

extension Shelf {
    func look(_ item: Item, _ tally: Tally, sealed: String?, now: Int) -> Inside? {
        guard let big = Walker(progress: tally, keep: .depth(depth)).survey(item.path) else { return nil }
        let found = read(big, item.path).filter { !$0.parts.isEmpty }
        // The program may have changed how it keeps things; then the folder is shown as it is.
        if found.isEmpty { return nil }
        var out = Inside(bytes: big.bytes, ties: big.ties)
        out.rest = rest
        out.closes = closes
        out.sealed = sealed
        out.keep(found.map { f in
            let r = f.rule ?? rule, main = f.parts.max { $0.big.bytes < $1.big.bytes }!
            var it = Item(name: f.title, path: "\(item.path)/\(main.rel)", what: r.what, symbol: r.symbol, after: r.after, care: r.care, bytes: f.parts.reduce(0) { $0 + $1.big.bytes })
            it.share(f.parts.reduce(into: Ties()) { $0.merge($1.big.ties) })
            it.quiet = r.quiet
            it.build = item.build || r.build
            it.finds = f.parts.reduce(into: Finds()) { $0.merge($1.big.finds) }
            it.newest = f.parts.map(\.big.newest).max() ?? 0
            it.idle = days(now, f.used ?? it.newest)
            it.by = f.used == nil ? .changed : .opened
            it.dev = main.big.dev
            it.ino = main.big.ino
            it.parts = f.parts.map { Item.Part(path: "\(item.path)/\($0.rel)", dev: $0.big.dev, ino: $0.big.ino, link: $0.big.link) }
            if f.folder, it.parts.count == 1 { it.folder = true; it.parts = [] }
            it.shownIn = item.path
            return it
        })
        return out
    }
}
