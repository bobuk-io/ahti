import Foundation

/// It comes back by itself, it is a program, it is the only copy, or the rules do not know.
public enum Care: String, Codable, Sendable, CaseIterable { case regen, app, own, unknown }

/// `hide`: never shown, nothing below it either. `open`: a plain container, only its content counts.
/// `unit`: one thing, never split by the scan. `dig`: one thing, but big recreatable parts go first.
public enum How: Sendable { case hide, open, unit, dig }

/// What a path is and what deleting it costs.
public struct Rule: Sendable {
    public var how: How
    public var care: Care
    public var what = ""
    public var after = ""
    public var symbol = "folder"
    /// Read without being written: macOS leaves no trace of use, so its age proves nothing.
    public var quiet = false
    /// A tool made it inside a person's project: other things may lie in it too.
    public var build = false
}

/// What stands in a folder; tells a Rust `target` from a folder that is only called so.
public struct Marks: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let git = Marks(rawValue: 1), cargo = Marks(rawValue: 2), swift = Marks(rawValue: 4)
    public static let venv = Marks(rawValue: 8), npm = Marks(rawValue: 16)

    static func of(_ name: String) -> Marks {
        switch name {
        case ".git": .git
        case "Cargo.toml": .cargo
        case "Package.swift": .swift
        case "pyvenv.cfg": .venv
        case "package.json": .npm
        default: []
        }
    }
}

/// The rules, by path below the home folder. Pure: no disk access. Everything not listed here is
/// either personal (user folders) or unknown (folders of programs), and neither is ever marked by
/// the app itself.
public enum Rules {
    static let hidden = Rule(how: .hide, care: .own)
    static let opened = Rule(how: .open, care: .own)

    static func regen(_ what: String, _ after: String, _ symbol: String, quiet: Bool = false) -> Rule {
        Rule(how: .unit, care: .regen, what: what, after: after, symbol: symbol, quiet: quiet)
    }
    /// What a tool builds or downloads into a project.
    static func build(_ what: String, _ after: String, _ symbol: String = "hammer") -> Rule {
        var r = regen(what, after, symbol)
        r.build = true
        return r
    }
    static func own(_ what: String, _ after: String, _ symbol: String) -> Rule {
        Rule(how: .unit, care: .own, what: what, after: after, symbol: symbol)
    }
    static func unknown(_ what: String) -> Rule {
        Rule(how: .dig, care: .unknown, what: what, after: L("A program may have kept settings and data here."), symbol: "questionmark.folder")
    }

    static let packages = [".app", ".photoslibrary", ".photolibrary", ".fcpbundle", ".imovielibrary", ".tvlibrary", ".musiclibrary",
                           ".logicx", ".band", ".utm", ".pvm", ".vmwarevm", ".lrdata", ".xcarchive", ".xctoolchain"]
    /// A folder that opens as one document.
    public static func isPackage(_ name: String) -> Bool { ends(name, packages) }

    static func ends(_ name: String, _ list: [String]) -> Bool { list.contains { name.hasSuffix($0) } }

    /// `beside` is the marks of the folder that holds it, `inside` its own.
    public static func home(_ rel: String, dir: Bool, beside: Marks = [], inside: Marks = []) -> Rule {
        if rel.isEmpty { return opened }
        let p = rel.split(separator: "/").map(String.init)
        let top = p[0], last = p[p.count - 1]
        if let r = Agent.rule(rel) { return r }
        if top == "Library" { return library(p, last, dir) }
        if top.hasPrefix(".") { return dot(rel, p) }
        if top == "Public" { return hidden }
        if top == "Applications" { return application(last, top: p.count == 1) }
        if rel == "go/pkg/mod" || rel.hasPrefix("go/pkg/mod/") { return regen(L("Go modules"), L("Go downloads them again when a project needs them."), "shippingbox") }
        if rel == "go/bin" { return own(L("Go programs"), L("go install brings it back."), "terminal") }
        if top == "sdk", p.count > 1, p[1].hasPrefix("go1") { return version("Go") }
        if condaNames.contains(top) {
            if p.count == 1 { return unknown("Python conda") }
            if p[1] == "pkgs" { return regen(L("conda cache"), L("Packages download again. Ready environments stay."), "shippingbox") }
            if p[1] == "envs", p.count > 2 { return own(L("conda environment"), L("It can be built again only if the list of its packages is saved."), "shippingbox") }
        }
        if p.count == 1, dir, ["Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures"].contains(top) { return opened }
        if dir, let r = project(last, beside, inside) { return r }
        return personal(last, dir)
    }

    static func project(_ last: String, _ beside: Marks, _ inside: Marks) -> Rule? {
        if last == "node_modules" { return build(L("npm packages"), L("Installing the packages of the project brings it back."), "shippingbox") }
        if last == "target", beside.contains(.cargo) { return build(L("Rust build"), L("Builds again."), "hammer") }
        if last == ".build", beside.contains(.swift) { return build(L("Swift build"), L("Builds again."), "hammer") }
        if inside.contains(.venv) { return build(L("Python environment"), L("Made again from the project's list of packages."), "shippingbox") }
        if [".next", ".nuxt", ".turbo", ".parcel-cache"].contains(last), beside.contains(.npm) { return build(L("Website build"), L("Builds again."), "hammer") }
        if last == "DerivedData" { return build(L("Xcode build"), L("Xcode builds it again."), "hammer") }
        if last == "CacheClip" { return build(L("DaVinci Resolve cache"), L("Resolve makes it again."), "film") }
        if ["__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox"].contains(last) { return build(L("Python cache"), L("Made again when needed."), "folder") }
        return nil
    }

    static func personal(_ name: String, _ dir: Bool) -> Rule {
        let last = name.lowercased()
        if last.hasSuffix(".app") { return application(name, top: false) }
        if name == ".git" { return own(L("git history"), L("All branches and versions of the project are lost."), "clock.arrow.circlepath") }
        if ends(last, [".photoslibrary", ".photolibrary"]) { return own(L("Photos library"), L("The photos are lost if they are not in iCloud."), "photo.on.rectangle") }
        if last.hasSuffix(" smart previews.lrdata") { return regen(L("Lightroom smart previews"), L("Without them you cannot edit photos of a disconnected disk."), "photo", quiet: true) }
        if last.hasSuffix(" previews.lrdata") { return regen(L("Lightroom previews"), L("Lightroom makes them again. Close it first."), "photo") }
        if ends(last, [".fcpbundle", ".imovielibrary", ".tvlibrary", ".musiclibrary", ".logicx", ".band"]) { return own(L("Project"), L("The project and its originals are lost."), "film") }
        if ends(last, [".utm", ".pvm", ".vmwarevm", ".vdi", ".qcow2", ".vmdk"]) { return own(L("Virtual machine"), L("The system and the files inside it are lost."), "desktopcomputer") }
        if ends(last, [".gguf", ".ggml", ".safetensors"]) { return regen(L("Language model"), L("Usually downloads again."), "cpu", quiet: true) }
        if ends(last, [".mov", ".mp4", ".mkv", ".avi", ".m4v", ".webm"]) { return own(L("Video"), L("Lost if there is no other copy."), "video") }
        if ends(last, [".zip", ".tar", ".gz", ".tgz", ".7z", ".rar", ".xz", ".zst", ".bz2"]) { return own(L("Archive"), L("Unpacked copies stay."), "archivebox") }
        if ends(last, [".dmg", ".iso", ".pkg", ".xip", ".ipsw", ".img"]) { return own(L("Disk image or installer"), L("Check whether you can download it again."), "opticaldisc") }
        if dir { return Rule(how: .dig, care: .own, what: L("Folder"), after: L("The files are lost if there are no other copies."), symbol: "folder") }
        return own(L("File"), L("Lost if there is no other copy."), "doc")
    }

    /// `top` is the applications folder itself.
    public static func application(_ last: String, top: Bool) -> Rule {
        if top { return opened }
        if last.hasPrefix("Install macOS") { return regen(L("macOS installer"), L("Downloads again from Apple."), "opticaldisc") }
        // Safari is a part of the system, though it shows up here.
        if ["Safari.app", "Utilities"].contains(last) { return hidden }
        if last.hasSuffix(".app") { return Rule(how: .unit, care: .app, what: L("App"), after: L("You can install it again."), symbol: "app") }
        return opened
    }

    /// Whether an app may be offered for removal: not one of Apple's, which belong to the system, and not Ahti itself.
    static func isOffered(_ name: String, identifier: String?) -> Bool {
        let id = (identifier ?? "").lowercased()
        return application(name, top: false).how != .hide && !id.hasPrefix("com.apple.") && id != "io.bobuk.ahti"
    }

    /// Whether the program may move this path below the shared applications folder: what stands right in it, or an app
    /// in a plain folder there. Never a part of an app.
    static func mayRemoveShared(_ rel: String) -> Bool {
        let p = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(p.count), !p.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || application($0, top: false).how == .hide }) else { return false }
        return p.count == 1 || !isPackage(p[0].lowercased()) && p[1].lowercased().hasSuffix(".app")
    }

    /// Whether a file that belongs to an app may go together with it. `mayRemove` is as strict as ever: only here, for the
    /// app that the person removes, do its settings and the saved state of its windows count as things.
    static func mayRemoveWithApp(_ rel: String) -> Bool {
        let p = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard p.count > 2, p[0] == "Library", let name = p.last?.lowercased(), !name.hasPrefix("."), name.contains("."), !name.contains("com.apple.") else { return false }
        switch p[1] {
        case "Preferences": return name.hasSuffix(".plist") && (p.count == 3 || p.count == 4 && p[2] == "ByHost")
        case "Saved Application State": return p.count == 3 && name.hasSuffix(".savedstate")
        case "Application Support", "Caches", "Logs", "Containers": return p.count == 3 && mayRemove(rel)
        default: return false
        }
    }

    static let cacheNames: Set<String> = ["Cache", "Caches", "Code Cache", "GPUCache", "CachedData", "ShaderCache", "GrShaderCache", "DawnCache",
                                          "CacheStorage", "Crashpad", "CachedExtensionVSIXs"]
    static let privateSupport: Set<String> = ["AddressBook", "CallHistoryDB", "CloudDocs", "Knowledge", "FileProvider", "iCloud", "Dock", "icdd",
                                              "DifferentialPrivacy", "TrustedPeersHelper"]

    /// Only the listed parts of ~/Library are looked at. Mail, messages, passwords, calendars, iCloud
    /// files and the rest never reach the list.
    static func library(_ p: [String], _ last: String, _ dir: Bool) -> Rule {
        let n = p.count
        if n == 1 { return opened }
        switch p[1] {
        case "Caches":
            if n == 2 { return opened }
            if ["CloudKit", "FamilyCircle", "com.apple.HomeKit"].contains(p[2]) { return hidden }
            return regen(L("Cache"), L("Made again when needed."), "folder")
        case "Logs": return n == 2 ? opened : regen(L("Logs"), L("Old records are no longer needed."), "doc.text")
        case "pnpm": return regen(L("pnpm store"), L("Packages download when you install."), "shippingbox")
        case "Developer": return developer(p)
        case "Application Support":
            if n == 2 { return opened }
            if p[2] == "MobileSync" { return n < 5 ? opened : own(L("iPhone or iPad backup"), L("There will be nothing to restore the device from."), "iphone") }
            if n > 3, let r = support(p) { return r }
            if p[2].hasPrefix("com.apple.") || privateSupport.contains(p[2]) { return hidden }
        case "Containers", "Group Containers":
            if n == 2 { return opened }
            if p[2].contains("com.apple.") { return hidden }
            if p[2] == "com.docker.docker" { return own(L("Docker disk"), L("Images and volumes with data are lost."), "shippingbox") }
            if p[2].contains("ru.keepcoder.Telegram") { return Rule(how: .unit, care: .own, what: L("Telegram data"), after: L("The login and secret chats are lost."), symbol: "paperplane") }
            if p[2].contains("net.whatsapp") { return own(L("WhatsApp data"), L("The chats and their files are lost."), "message") }
        case "Android":
            if n == 2 { return opened }
            return p[2] == "sdk" ? regen("Android SDK", L("Downloads again in Android Studio."), "hammer", quiet: true) : hidden
        case "org.swift.swiftpm":
            if n == 2 || (n == 3 && p[2] == "swift-sdks") { return opened }
            return p[2] == "swift-sdks" ? version("Swift SDK") : hidden
        case "Java":
            if n == 2 || (n == 3 && p[2] == "JavaVirtualMachines") { return opened }
            return p[2] == "JavaVirtualMachines" ? regen("Java", L("Downloads again."), "hammer", quiet: true) : hidden
        case "iTunes":
            if n == 2 { return opened }
            return p[2].hasSuffix("Software Updates") ? regen(L("iPhone and iPad firmware"), L("Downloads again with an update."), "iphone") : hidden
        default: return hidden
        }
        if n == 3 { return unknown(p[1] == "Application Support" ? L("Data of a program") : L("Folder of a program")) }
        if dir, cacheNames.contains(last) { return regen(L("Cache"), L("Made again when needed."), "folder") }
        return opened
    }

    /// Well-known parts of programs that keep their own data beside what they can make again.
    static func support(_ p: [String]) -> Rule? {
        let rel = p.dropFirst(2).joined(separator: "/")
        for name in ["Media Cache Files", "Media Cache", "Peak Files"] where rel == "Adobe/Common/\(name)" || rel.hasPrefix("Adobe/Common/\(name)/") {
            return regen(L("Adobe media cache"), L("Premiere and After Effects make it again. Close them first."), "film")
        }
        if rel.hasPrefix("Google/Chrome/OptGuideOnDeviceModel") { return regen(L("AI model in Chrome"), L("Chrome downloads it again if it is turned on."), "cpu", quiet: true) }
        if rel.hasPrefix("Spotify/PersistentCache") { return regen(L("Spotify cache"), L("Music downloads again, offline music too."), "music.note") }
        if rel.hasPrefix("CrossOver/Bottles/") { return own(L("CrossOver bottle"), L("The Windows programs and their data are lost."), "desktopcomputer") }
        // The virtual machine of Cowork: the system in it is downloaded again, its sessions are not.
        if rel == "Claude/vm_bundles" || rel.hasPrefix("Claude/vm_bundles/") { return own(L("Claude virtual machine"), L("Claude downloads it again, about 10 GB. Cowork sessions inside it are lost."), "desktopcomputer") }
        if rel == "Claude/claude-code" || rel.hasPrefix("Claude/claude-code/") { return regen(L("Claude Code inside Claude"), L("Claude downloads it again."), "terminal", quiet: true) }
        if rel.hasPrefix("fnm/node-versions/") { return version("Node.js") }
        return nil
    }

    static let condaNames: Set<String> = ["miniconda3", "anaconda3", "miniforge3", "mambaforge", "miniconda", "anaconda", "micromamba"]

    static func version(_ what: String) -> Rule { regen(what, L("Installs again. Everything installed into this version is lost."), "hammer", quiet: true) }
    /// Where version managers keep what they installed.
    static let versions = [(".nvm/versions/node", "Node.js"), (".local/share/fnm/node-versions", "Node.js"), (".pyenv/versions", "Python"), (".rbenv/versions", "Ruby"),
                           (".sdkman/candidates", "SDKMAN"), (".asdf/installs", L("asdf tools")), (".volta/tools/image", L("Volta tools")),
                           (".local/share/uv/python", L("Python from uv")), (".local/share/mise/installs", L("mise tools")), (".rustup/toolchains", "Rust"), (".swiftpm/swift-sdks", "Swift SDK"), (".ghcup/ghc", "Haskell"), (".gem/ruby", L("Ruby packages")), (".gradle/wrapper/dists", "Gradle"), (".gradle/jdks", L("Java for Gradle"))]

    static func developer(_ p: [String]) -> Rule {
        let n = p.count
        if n == 2 { return opened }
        if p[2] == "CoreSimulator" {
            if n == 3 { return opened }
            if p[3] == "Caches" { return regen(L("Simulator cache"), L("Made again when needed."), "iphone") }
            return regen(L("Xcode simulators"), L("Apps and data in the simulators are lost. The simulators themselves are made in Xcode."), "iphone", quiet: true)
        }
        if p[2] == "Toolchains" { return n == 3 ? opened : version("Swift") }
        if p[2] == "XCTestDevices" { return regen(L("Test simulators"), L("Xcode makes them when tests run."), "iphone") }
        if p[2] != "Xcode" { return unknown(L("Development data")) }
        if n == 3 { return opened }
        if p[3] == "DerivedData" { return n == 4 ? opened : build(L("Xcode build"), L("Xcode builds it again. The first build takes longer."), "hammer") }
        if p[3] == "Archives" { return own(L("App Store builds"), L("Old crash reports can no longer be read."), "tray.full") }
        if p[3].hasSuffix("DeviceSupport") { return n == 4 ? opened : regen(L("Device symbols"), L("Xcode downloads them when the device is connected."), "iphone") }
        if p[3] == "UserData" {
            // Snippets, themes and key bindings lie beside the previews.
            if n == 4 { return opened }
            return p[4] == "Previews" ? regen(L("SwiftUI preview cache"), L("Xcode makes it again."), "iphone") : hidden
        }
        return unknown(L("Xcode data"))
    }

    static let privateDots: Set<String> = [".Trash", ".ssh", ".gnupg", ".config", ".aws", ".kube", ".git", ".DS_Store", ".CFUserTextEncoding",
                                           ".password-store", ".zsh_sessions"]
    static let packs = [(".npm", L("npm cache")), (".bun/install/cache", L("Bun cache")), (".gradle/caches", L("Gradle cache")), (".m2/repository", L("Maven packages")),
                        (".cargo/registry", L("Cargo packages")), (".cargo/git", L("Cargo packages")), (".pnpm-store", L("pnpm store")), (".yarn/cache", L("Yarn cache")),
                        (".nuget/packages", L("NuGet packages")), (".cocoapods/repos", L("CocoaPods catalog")), (".pub-cache", L("Dart packages")), (".node-gyp", L("node-gyp cache")), (".yarn/berry/cache", L("Yarn cache")), (".cabal/packages", L("Haskell packages")), (".ivy2/cache", L("Ivy packages")), (".composer/cache", L("Composer cache")), (".konan/dependencies", L("Kotlin/Native tools")), (".bundle/cache", L("Bundler cache"))]

    static func dot(_ rel: String, _ p: [String]) -> Rule {
        func within(_ base: String) -> Bool { rel == base || rel.hasPrefix(base + "/") }
        if privateDots.contains(p[0]) { return hidden }
        for m in [".cache/huggingface", ".ollama", ".lmstudio", ".cache/lm-studio", ".cache/whisper", ".cache/torch"] where within(m) {
            return regen(L("Language models"), L("They download again the next time they are used."), "cpu", quiet: true)
        }
        if p[0] == ".cache" { return p.count == 1 ? opened : regen(p[1] == "uv" ? L("uv cache") : L("Cache"), p[1] == "uv" ? L("Packages download again.") : L("Made again when needed."), "shippingbox") }
        for (path, what) in packs {
            if within(path) { return regen(what, L("Downloads again when a project needs it."), "shippingbox") }
            if path.hasPrefix(rel + "/") { return opened }
        }
        for (path, what) in versions {
            if within(path) { return version(what) }
            if path.hasPrefix(rel + "/") { return opened }
        }
        if within(".vagrant.d/boxes") { return regen(L("Vagrant boxes"), L("Vagrant downloads them again."), "desktopcomputer", quiet: true) }
        if rel == ".vagrant.d" || rel == ".android" { return opened }
        if within(".android/avd") { return own(L("Android emulators"), L("The apps and data inside are lost. A new emulator is made in Android Studio."), "iphone.gen1") }
        if p[0] == ".android" { return hidden }
        if [".lima", ".colima"].contains(p[0]) { return p.count == 1 ? opened : own(L("Virtual machine"), L("The system and the files inside it are lost."), "desktopcomputer") }
        if within(".vscode/extensions") { return regen(L("Editor extensions"), L("They install again from the editor."), "puzzlepiece.extension", quiet: true) }
        // Cargo and rustup themselves live there.
        if within(".cargo/bin") || p[0] == ".rustup" || p[0] == ".swiftpm" { return hidden }
        if within(".local/share/uv/tools") { return p.count == 4 ? regen(L("uv tools"), L("uv tool install brings them back."), "terminal", quiet: true) : version(L("uv tool")) }
        for base in [".local/pipx", ".local/share/pipx"] {
            if within(base + "/venvs") { return regen(L("pipx programs"), L("pipx install brings them back."), "terminal", quiet: true) }
            if rel == base { return opened }
        }
        if p[0] == ".local" {
            if [".local", ".local/share", ".local/share/uv", ".local/share/mise"].contains(rel) { return opened }
            if within(".local/share/keyrings") { return hidden }
        }
        return unknown(L("Hidden folder of a program"))
    }

    /// Whether the program may move this path at all: some folder on the way is a thing of its own,
    /// none is private, and it is not a piece of a package.
    public static func mayRemove(_ rel: String) -> Bool {
        let p = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if p.isEmpty || p.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return false }
        // The folder of an agent as a whole or a part from the table, nothing between and nothing deeper.
        if let r = Agent.rule(rel) { return r.how != .hide }
        if let i = p.dropLast().firstIndex(where: isPackage) {
            // Inside a library of Final Cut or iMovie only what the program makes itself.
            guard Shelf.isVideoLibrary(p[i]), p.count == i + 3, Shelf.madeByVideoEditor.contains(p[i + 2]) else { return false }
        }
        var found = false
        for i in 1...p.count {
            switch home(p[0..<i].joined(separator: "/"), dir: true).how {
            case .hide: return false
            case .unit, .dig: found = true
            case .open: break
            }
        }
        return found
    }

    /// Why the parts of a folder cannot be removed one by one, or nil. `rel` is the folder looked into.
    public static func sealed(_ rel: String) -> String? {
        func within(_ base: String) -> Bool { rel == base || rel.hasPrefix(base + "/") }
        let p = rel.split(separator: "/").map(String.init)
        if within(".cache/uv") { return L("The uv cache could not be read. Only uv cache prune cleans its parts.") }
        if p.contains("node_modules") { return L("Here you can see what takes the space. Remove node_modules as a whole: the project does not build without one of its packages.") }
        if within(".local/share/uv/tools") { return L("The command uv tool uninstall removes these programs.") }
        if within(".local/pipx/venvs") || within(".local/share/pipx/venvs") { return L("The command pipx uninstall removes these programs.") }
        if within("Library/Caches/pip") || within("Library/Caches/go-build") { return L("The names here say nothing. Remove the whole folder.") }
        if within(".vscode/extensions") { return L("Extensions are removed in the editor itself.") }
        if within("Library/Android/sdk") { return L("The Android SDK could not be read. Its parts are removed in Android Studio: SDK Manager.") }
        if p.contains(where: { $0.contains("ru.keepcoder.Telegram") }) { return L("Telegram cleans its media itself: Settings, Data and Storage.") }
        if p.contains(where: { $0.contains("net.whatsapp") }) { return L("WhatsApp cleans its files itself: Settings, Storage and Data.") }
        if p.count > 1, [".lima", ".colima"].contains(p[0]) { return L("A virtual machine works only as a whole.") }
        if within(".ollama") { return L("Ollama models share parts. Delete them with ollama rm.") }
        if within("Library/pnpm") || within(".pnpm-store") { return L("pnpm packages share files. pnpm store prune removes what is not needed.") }
        if within(".npm/_cacache") { return L("The npm cache could not be read. npm cache clean --force cleans it.") }
        if within("Library/Containers/com.docker.docker") { return L("Docker keeps everything on one disk, so its parts cannot be removed here.") }
        if within("Library/Developer/CoreSimulator/Devices") { return L("Simulators are removed in Xcode: Window, Devices and Simulators.") }
        if p.count >= 5, p[2] == "MobileSync" { return L("A backup works only as a whole.") }
        if p.contains(".git") { return L("A git history works only as a whole.") }
        if within(".cache/huggingface"), p.contains(where: { $0.hasPrefix("models--") || $0.hasPrefix("datasets--") }) { return L("The parts of a model belong together. Delete the whole model.") }
        return nil
    }

    /// Which program a folder may belong to, by its name: folders of containers and caches are named so.
    public static func bundleIDs(_ path: String) -> [String] {
        let p = path.split(separator: "/").map(String.init)
        guard p.count > 2, ["Caches", "Containers", "Group Containers", "Application Support"].contains(p[p.count - 2]), p[p.count - 3] == "Library" else { return [] }
        var id = p[p.count - 1].replacing(/^[A-Z0-9]{10}\./, with: "").replacing(/^group\./, with: "").replacing(/\.(ShipIt|shared)$/, with: "")
        guard id.split(separator: ".").count > 2 else { return [] }
        // "com.foo.app.helper" belongs to "com.foo.app".
        var out = [id]
        if let dot = id.lastIndex(of: "."), id.split(separator: ".").count > 3 { id = String(id[..<dot]); out.append(id) }
        return out
    }

    /// The folder with the disk that Docker keeps everything on.
    public static func isDockerDisk(_ path: String) -> Bool { path.hasSuffix("/Library/Containers/com.docker.docker") }

    /// The folder in Containers or Group Containers that a path is or lies in.
    public static func container(_ path: String) -> String? {
        let p = path.split(separator: "/")
        guard let i = p.indices.dropLast(2).first(where: { p[$0] == "Library" && ["Containers", "Group Containers"].contains(p[$0 + 1]) }) else { return nil }
        return "/" + p[...(i + 2)].joined(separator: "/")
    }

    /// Whose container this is, by the note macOS keeps in it. `name` is the name of the folder: the same identifier,
    /// or a UUID for an app from the iPhone. Anything else, and whatever may belong to more than one app, is unclear.
    static func owner(_ note: Data, folder name: String) -> Owner {
        guard let all = try? PropertyListSerialization.propertyList(from: note, format: nil) as? [String: Any], let id = all["MCMMetadataIdentifier"] as? String,
              id.wholeMatch(of: /[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+/) != nil, UUID(uuidString: name) != nil || name.lowercased() == id.lowercased() else { return .unclear }
        let small = id.lowercased()
        // macOS does not list its own parts as apps, and a group or a team has several.
        if small.hasPrefix("com.apple.") || small.hasPrefix("group.") || id.prefixMatch(of: /[A-Z0-9]{10}\./) != nil { return .unclear }
        // A part of an app is not found by its identifier, though the app may be there under a name one cannot tell from it.
        if let last = small.split(separator: ".").last, ["helper", "agent", "daemon", "service", "xpc", "extension", "plugin", "widget", "launcher"].contains(where: { last.contains($0) }) { return .unclear }
        return .app(id)
    }

    /// "nightly-2026-01-02-aarch64-apple-darwin" is "Rust nightly-2026-01-02".
    static func rust(_ toolchain: String) -> String { "Rust " + toolchain.replacing(/-(aarch64|x86_64)-apple-darwin$/, with: "") }

    static let genericNames: Set<String> = ["node_modules", "target", ".build", ".venv", "venv", ".next", "Cache", "Caches", "Code Cache", "GPUCache",
                                            "CachedData", "DerivedData", "Backup", "registry", "caches", "cache", "packages", "repository", "Devices",
                                            "Archives", "python", "installs"]

    static let titles = [(".android/avd", L("Android emulators")), ("Library/Android/sdk", "Android SDK"), ("CoreSimulator/Devices", L("Xcode simulators")), ("Developer/XCTestDevices", L("Test simulators")),
                         ("go/pkg/mod", L("Go modules")), ("go/bin", L("Go programs")), (".local/share/uv/tools", L("uv tools")), (".local/share/uv/python", L("Python from uv")), (".local/share/mise/installs", L("mise tools")),
                         (".cargo/registry", L("Cargo packages")), (".cargo/git", L("Cargo packages from git")), (".m2/repository", L("Maven packages")), (".gradle/caches", L("Gradle cache")), (".gradle/wrapper/dists", L("Gradle versions")),
                         (".bun/install/cache", L("Bun cache")), (".npm", L("npm cache")), (".nvm/versions/node", L("Node.js versions")), (".pyenv/versions", L("Python versions")), (".rbenv/versions", L("Ruby versions")),
                         ("Library/Caches/org.swift.swiftpm", L("SwiftPM cache")), ("Library/Developer/Xcode/Archives", L("Xcode archives")), (".vagrant.d/boxes", L("Vagrant boxes")), ("Library/Caches/ms-playwright", L("Playwright browsers"))]

    /// The name on the map. A generic name gets its folder in front: "blog / node_modules".
    public static func title(_ path: String) -> String {
        let p = path.split(separator: "/").map(String.init)
        guard let last = p.last else { return path }
        if last.hasSuffix(".app") { return String(last.dropLast(4)) }
        if let name = Agent.title(path) { return name }
        for (end, name) in titles where path.hasSuffix("/" + end) { return name }
        if p.count > 2, p[p.count - 3] == ".rustup", p[p.count - 2] == "toolchains" { return rust(last) }
        if p.count > 2, genericNames.contains(last) { return "\(p[p.count - 2]) / \(last)" }
        return last
    }
}
