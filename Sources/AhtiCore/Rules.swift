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
    static func own(_ what: String, _ after: String, _ symbol: String) -> Rule {
        Rule(how: .unit, care: .own, what: what, after: after, symbol: symbol)
    }
    static func unknown(_ what: String) -> Rule {
        Rule(how: .dig, care: .unknown, what: what, after: "Программа могла хранить здесь настройки и данные.", symbol: "questionmark.folder")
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
        if rel == "go/pkg/mod" || rel.hasPrefix("go/pkg/mod/") { return regen("Модули Go", "Go скачает их снова, когда понадобятся проекту.", "shippingbox") }
        if rel == "go/bin" { return own("Программы Go", "Вернёт go install.", "terminal") }
        if top == "sdk", p.count > 1, p[1].hasPrefix("go1") { return version("Go") }
        if condaNames.contains(top) {
            if p.count == 1 { return unknown("Python conda") }
            if p[1] == "pkgs" { return regen("Кэш conda", "Пакеты скачаются заново. Готовые окружения останутся.", "shippingbox") }
            if p[1] == "envs", p.count > 2 { return own("Окружение conda", "Собрать его снова можно, только если сохранён список пакетов.", "shippingbox") }
        }
        if p.count == 1, dir, ["Documents", "Desktop", "Downloads", "Movies", "Music", "Pictures"].contains(top) { return opened }
        if dir, let r = project(last, beside, inside) { return r }
        return personal(last, dir)
    }

    static func project(_ last: String, _ beside: Marks, _ inside: Marks) -> Rule? {
        if last == "node_modules" { return regen("Пакеты npm", "Вернёт установка пакетов в проекте.", "shippingbox") }
        if last == "target", beside.contains(.cargo) { return regen("Сборка Rust", "Соберётся заново.", "hammer") }
        if last == ".build", beside.contains(.swift) { return regen("Сборка Swift", "Соберётся заново.", "hammer") }
        if inside.contains(.venv) { return regen("Окружение Python", "Создаётся заново из списка пакетов проекта.", "shippingbox") }
        if [".next", ".nuxt", ".turbo", ".parcel-cache"].contains(last), beside.contains(.npm) { return regen("Сборка сайта", "Соберётся заново.", "hammer") }
        if last == "DerivedData" { return regen("Сборка Xcode", "Xcode соберёт заново.", "hammer") }
        if last == "CacheClip" { return regen("Кэш DaVinci Resolve", "Resolve создаст его снова.", "film") }
        if ["__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox"].contains(last) { return regen("Кэш Python", "Создастся заново.", "folder") }
        return nil
    }

    static func personal(_ name: String, _ dir: Bool) -> Rule {
        let last = name.lowercased()
        if last.hasSuffix(".app") { return application(name, top: false) }
        if name == ".git" { return own("История git", "Пропадут все ветки и версии проекта.", "clock.arrow.circlepath") }
        if ends(last, [".photoslibrary", ".photolibrary"]) { return own("Библиотека Фото", "Снимки пропадут, если их нет в iCloud.", "photo.on.rectangle") }
        if last.hasSuffix(" smart previews.lrdata") { return regen("Смарт-превью Lightroom", "Без них нельзя править снимки с отключённого диска.", "photo", quiet: true) }
        if last.hasSuffix(" previews.lrdata") { return regen("Превью Lightroom", "Lightroom создаст их снова. Сначала закройте его.", "photo") }
        if ends(last, [".fcpbundle", ".imovielibrary", ".tvlibrary", ".musiclibrary", ".logicx", ".band"]) { return own("Проект", "Проект и исходники пропадут.", "film") }
        if ends(last, [".utm", ".pvm", ".vmwarevm", ".vdi", ".qcow2", ".vmdk"]) { return own("Виртуальная машина", "Система и файлы внутри неё пропадут.", "desktopcomputer") }
        if ends(last, [".gguf", ".ggml", ".safetensors"]) { return regen("Языковая модель", "Обычно скачивается заново.", "cpu", quiet: true) }
        if ends(last, [".mov", ".mp4", ".mkv", ".avi", ".m4v", ".webm"]) { return own("Видео", "Пропадёт, если других копий нет.", "video") }
        if ends(last, [".zip", ".tar", ".gz", ".tgz", ".7z", ".rar", ".xz", ".zst", ".bz2"]) { return own("Архив", "Распакованные копии не пострадают.", "archivebox") }
        if ends(last, [".dmg", ".iso", ".pkg", ".xip", ".ipsw", ".img"]) { return own("Образ диска или установщик", "Проверьте, можно ли скачать его снова.", "opticaldisc") }
        if dir { return Rule(how: .dig, care: .own, what: "Папка", after: "Файлы пропадут, если других копий нет.", symbol: "folder") }
        return own("Файл", "Пропадёт, если других копий нет.", "doc")
    }

    /// `top` is the applications folder itself.
    public static func application(_ last: String, top: Bool) -> Rule {
        if top { return opened }
        if last.hasPrefix("Install macOS") { return regen("Установщик macOS", "Скачается с сайта Apple.", "opticaldisc") }
        // Safari is a part of the system, though it shows up here.
        if ["Safari.app", "Utilities"].contains(last) { return hidden }
        if last.hasSuffix(".app") { return Rule(how: .unit, care: .app, what: "Программа", after: "Её можно установить заново.", symbol: "app") }
        return opened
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
            return regen("Кэш", "Создастся заново.", "folder")
        case "Logs": return n == 2 ? opened : regen("Журналы", "Старые записи больше не понадобятся.", "doc.text")
        case "pnpm": return regen("Хранилище pnpm", "Пакеты скачаются при установке.", "shippingbox")
        case "Developer": return developer(p)
        case "Application Support":
            if n == 2 { return opened }
            if p[2] == "MobileSync" { return n < 5 ? opened : own("Резервная копия iPhone или iPad", "Восстановить устройство будет не из чего.", "iphone") }
            if n > 3, let r = support(p) { return r }
            if p[2].hasPrefix("com.apple.") || privateSupport.contains(p[2]) { return hidden }
        case "Containers", "Group Containers":
            if n == 2 { return opened }
            if p[2].contains("com.apple.") { return hidden }
            if p[2] == "com.docker.docker" { return own("Диск Docker", "Пропадут образы и тома с данными.", "shippingbox") }
            if p[2].contains("ru.keepcoder.Telegram") { return Rule(how: .unit, care: .own, what: "Данные Telegram", after: "Пропадёт вход и секретные чаты.", symbol: "paperplane") }
            if p[2].contains("net.whatsapp") { return own("Данные WhatsApp", "Пропадёт переписка и файлы из неё.", "message") }
        case "Android":
            if n == 2 { return opened }
            return p[2] == "sdk" ? regen("Android SDK", "Скачается заново в Android Studio.", "hammer", quiet: true) : hidden
        case "org.swift.swiftpm":
            if n == 2 || (n == 3 && p[2] == "swift-sdks") { return opened }
            return p[2] == "swift-sdks" ? version("Swift SDK") : hidden
        case "Java":
            if n == 2 || (n == 3 && p[2] == "JavaVirtualMachines") { return opened }
            return p[2] == "JavaVirtualMachines" ? regen("Java", "Скачается заново.", "hammer", quiet: true) : hidden
        case "iTunes":
            if n == 2 { return opened }
            return p[2].hasSuffix("Software Updates") ? regen("Прошивки iPhone и iPad", "Скачаются заново при обновлении.", "iphone") : hidden
        default: return hidden
        }
        if n == 3 { return unknown(p[1] == "Application Support" ? "Данные программы" : "Папка программы") }
        if dir, cacheNames.contains(last) { return regen("Кэш", "Создастся заново.", "folder") }
        return opened
    }

    /// Well-known parts of programs that keep their own data beside what they can make again.
    static func support(_ p: [String]) -> Rule? {
        let rel = p.dropFirst(2).joined(separator: "/")
        for name in ["Media Cache Files", "Media Cache", "Peak Files"] where rel == "Adobe/Common/\(name)" || rel.hasPrefix("Adobe/Common/\(name)/") {
            return regen("Медиакэш Adobe", "Premiere и After Effects создадут его снова. Сначала закройте их.", "film")
        }
        if rel.hasPrefix("Google/Chrome/OptGuideOnDeviceModel") { return regen("Модель ИИ в Chrome", "Chrome скачает её снова, если она включена.", "cpu", quiet: true) }
        if rel.hasPrefix("Spotify/PersistentCache") { return regen("Кэш Spotify", "Музыка скачается заново, загруженное для офлайна тоже.", "music.note") }
        if rel.hasPrefix("CrossOver/Bottles/") { return own("Бутылка CrossOver", "Программы Windows и их данные пропадут.", "desktopcomputer") }
        // The virtual machine of Cowork: the system in it is downloaded again, its sessions are not.
        if rel == "Claude/vm_bundles" || rel.hasPrefix("Claude/vm_bundles/") { return own("Виртуальная машина Claude", "Claude скачает её снова, около 10 ГБ. Сеансы Cowork внутри неё пропадут.", "desktopcomputer") }
        if rel == "Claude/claude-code" || rel.hasPrefix("Claude/claude-code/") { return regen("Claude Code внутри Claude", "Claude скачает его снова.", "terminal", quiet: true) }
        if rel.hasPrefix("fnm/node-versions/") { return version("Node.js") }
        return nil
    }

    static let condaNames: Set<String> = ["miniconda3", "anaconda3", "miniforge3", "mambaforge", "miniconda", "anaconda", "micromamba"]

    static func version(_ what: String) -> Rule { regen(what, "Поставится заново. Всё, что установлено внутрь этой версии, пропадёт.", "hammer", quiet: true) }
    /// Where version managers keep what they installed.
    static let versions = [(".nvm/versions/node", "Node.js"), (".local/share/fnm/node-versions", "Node.js"), (".pyenv/versions", "Python"), (".rbenv/versions", "Ruby"),
                           (".sdkman/candidates", "SDKMAN"), (".asdf/installs", "Инструменты asdf"), (".volta/tools/image", "Инструменты Volta"),
                           (".local/share/uv/python", "Python от uv"), (".local/share/mise/installs", "Инструменты mise"), (".rustup/toolchains", "Rust"), (".swiftpm/swift-sdks", "Swift SDK"), (".ghcup/ghc", "Haskell"), (".gem/ruby", "Пакеты Ruby"), (".gradle/wrapper/dists", "Gradle"), (".gradle/jdks", "Java для Gradle")]

    static func developer(_ p: [String]) -> Rule {
        let n = p.count
        if n == 2 { return opened }
        if p[2] == "CoreSimulator" {
            if n == 3 { return opened }
            if p[3] == "Caches" { return regen("Кэш симуляторов", "Создастся заново.", "iphone") }
            return regen("Симуляторы Xcode", "Программы и данные в симуляторах пропадут. Сами симуляторы создаются в Xcode.", "iphone", quiet: true)
        }
        if p[2] == "Toolchains" { return n == 3 ? opened : version("Swift") }
        if p[2] == "XCTestDevices" { return regen("Симуляторы для тестов", "Xcode создаст их при запуске тестов.", "iphone") }
        if p[2] != "Xcode" { return unknown("Данные разработки") }
        if n == 3 { return opened }
        if p[3] == "DerivedData" { return n == 4 ? opened : regen("Сборка Xcode", "Xcode соберёт заново. Первая сборка будет дольше.", "hammer") }
        if p[3] == "Archives" { return own("Сборки для App Store", "Не получится разобрать старые отчёты о сбоях.", "tray.full") }
        if p[3].hasSuffix("DeviceSupport") { return n == 4 ? opened : regen("Символы устройства", "Xcode скачает их, когда устройство подключится.", "iphone") }
        if p[3] == "UserData" {
            // Snippets, themes and key bindings lie beside the previews.
            if n == 4 { return opened }
            return p[4] == "Previews" ? regen("Кэш превью SwiftUI", "Xcode создаст его снова.", "iphone") : hidden
        }
        return unknown("Данные Xcode")
    }

    static let privateDots: Set<String> = [".Trash", ".ssh", ".gnupg", ".config", ".aws", ".kube", ".git", ".DS_Store", ".CFUserTextEncoding",
                                           ".password-store", ".zsh_sessions"]
    static let packs = [(".npm", "Кэш npm"), (".bun/install/cache", "Кэш Bun"), (".gradle/caches", "Кэш Gradle"), (".m2/repository", "Пакеты Maven"),
                        (".cargo/registry", "Пакеты Cargo"), (".cargo/git", "Пакеты Cargo"), (".pnpm-store", "Хранилище pnpm"), (".yarn/cache", "Кэш Yarn"),
                        (".nuget/packages", "Пакеты NuGet"), (".cocoapods/repos", "Каталог CocoaPods"), (".pub-cache", "Пакеты Dart"), (".node-gyp", "Кэш node-gyp"), (".yarn/berry/cache", "Кэш Yarn"), (".cabal/packages", "Пакеты Haskell"), (".ivy2/cache", "Пакеты Ivy"), (".composer/cache", "Кэш Composer"), (".konan/dependencies", "Инструменты Kotlin/Native"), (".bundle/cache", "Кэш Bundler")]

    static func dot(_ rel: String, _ p: [String]) -> Rule {
        func within(_ base: String) -> Bool { rel == base || rel.hasPrefix(base + "/") }
        if privateDots.contains(p[0]) { return hidden }
        for m in [".cache/huggingface", ".ollama", ".lmstudio", ".cache/lm-studio", ".cache/whisper", ".cache/torch"] where within(m) {
            return regen("Языковые модели", "Скачаются заново при следующем обращении.", "cpu", quiet: true)
        }
        if p[0] == ".cache" { return p.count == 1 ? opened : regen(p[1] == "uv" ? "Кэш uv" : "Кэш", p[1] == "uv" ? "Пакеты скачаются заново." : "Создастся заново.", "shippingbox") }
        for (path, what) in packs {
            if within(path) { return regen(what, "Скачается заново, когда понадобится проекту.", "shippingbox") }
            if path.hasPrefix(rel + "/") { return opened }
        }
        for (path, what) in versions {
            if within(path) { return version(what) }
            if path.hasPrefix(rel + "/") { return opened }
        }
        if within(".vagrant.d/boxes") { return regen("Образы Vagrant", "Vagrant скачает их снова.", "desktopcomputer", quiet: true) }
        if rel == ".vagrant.d" || rel == ".android" { return opened }
        if within(".android/avd") { return own("Эмуляторы Android", "Программы и данные внутри пропадут. Новый эмулятор создаётся в Android Studio.", "iphone.gen1") }
        if p[0] == ".android" { return hidden }
        if [".lima", ".colima"].contains(p[0]) { return p.count == 1 ? opened : own("Виртуальная машина", "Система и файлы внутри неё пропадут.", "desktopcomputer") }
        if within(".vscode/extensions") { return regen("Расширения редактора", "Поставятся заново из редактора.", "puzzlepiece.extension", quiet: true) }
        // Cargo and rustup themselves live there.
        if within(".cargo/bin") || p[0] == ".rustup" || p[0] == ".swiftpm" { return hidden }
        if within(".local/share/uv/tools") { return p.count == 4 ? regen("Программы uv", "Поставятся снова через uv tool install.", "terminal", quiet: true) : version("Программа uv") }
        for base in [".local/pipx", ".local/share/pipx"] {
            if within(base + "/venvs") { return regen("Программы pipx", "Поставятся снова через pipx install.", "terminal", quiet: true) }
            if rel == base { return opened }
        }
        if p[0] == ".local" {
            if [".local", ".local/share", ".local/share/uv", ".local/share/mise"].contains(rel) { return opened }
            if within(".local/share/keyrings") { return hidden }
        }
        return unknown("Скрытая папка программы")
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
        if within(".cache/uv") { return "Не удалось разобрать кэш uv. Его части чистит только uv cache prune." }
        if p.contains("node_modules") { return "Здесь можно посмотреть, что весит. Убирайте node_modules целиком: без одного пакета проект не соберётся." }
        if within(".local/share/uv/tools") { return "Эти программы удаляет команда uv tool uninstall." }
        if within(".local/pipx/venvs") || within(".local/share/pipx/venvs") { return "Эти программы удаляет команда pipx uninstall." }
        if within("Library/Caches/pip") || within("Library/Caches/go-build") { return "Имена здесь ничего не говорят. Уберите папку целиком." }
        if within(".vscode/extensions") { return "Расширения удаляются в самом редакторе." }
        if within("Library/Android/sdk") { return "Не удалось разобрать Android SDK. Его части удаляются в Android Studio: SDK Manager." }
        if p.contains(where: { $0.contains("ru.keepcoder.Telegram") }) { return "Медиа чистит сам Telegram: Настройки, Данные и память." }
        if p.contains(where: { $0.contains("net.whatsapp") }) { return "Файлы чистит сам WhatsApp: Настройки, Данные и хранилище." }
        if p.count > 1, [".lima", ".colima"].contains(p[0]) { return "Виртуальная машина работает только целиком." }
        if within(".ollama") { return "Модели Ollama делят общие части. Удаляйте их командой ollama rm." }
        if within("Library/pnpm") || within(".pnpm-store") { return "Пакеты pnpm делят общие файлы. Лишнее убирает pnpm store prune." }
        if within(".npm/_cacache") { return "Не удалось разобрать кэш npm. Его чистит npm cache clean --force." }
        if within("Library/Containers/com.docker.docker") { return "Docker хранит всё одним диском. Место освобождает docker system prune." }
        if within("Library/Developer/CoreSimulator/Devices") { return "Симуляторы удаляются в Xcode: Window, Devices and Simulators." }
        if p.count >= 5, p[2] == "MobileSync" { return "Резервная копия работает только целиком." }
        if p.contains(".git") { return "История git работает только целиком." }
        if within(".cache/huggingface"), p.contains(where: { $0.hasPrefix("models--") || $0.hasPrefix("datasets--") }) { return "Части модели связаны. Удаляйте модель целиком." }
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

    /// "nightly-2026-01-02-aarch64-apple-darwin" is "Rust nightly-2026-01-02".
    static func rust(_ toolchain: String) -> String { "Rust " + toolchain.replacing(/-(aarch64|x86_64)-apple-darwin$/, with: "") }

    static let genericNames: Set<String> = ["node_modules", "target", ".build", ".venv", "venv", ".next", "Cache", "Caches", "Code Cache", "GPUCache",
                                            "CachedData", "DerivedData", "Backup", "registry", "caches", "cache", "packages", "repository", "Devices",
                                            "Archives", "python", "installs"]

    static let titles = [(".android/avd", "Эмуляторы Android"), ("Library/Android/sdk", "Android SDK"), ("CoreSimulator/Devices", "Симуляторы Xcode"), ("Developer/XCTestDevices", "Симуляторы для тестов"),
                         ("go/pkg/mod", "Модули Go"), ("go/bin", "Программы Go"), (".local/share/uv/tools", "Программы uv"), (".local/share/uv/python", "Python от uv"), (".local/share/mise/installs", "Инструменты mise"),
                         (".cargo/registry", "Пакеты Cargo"), (".cargo/git", "Пакеты Cargo из git"), (".m2/repository", "Пакеты Maven"), (".gradle/caches", "Кэш Gradle"), (".gradle/wrapper/dists", "Версии Gradle"),
                         (".bun/install/cache", "Кэш Bun"), (".npm", "Кэш npm"), (".nvm/versions/node", "Версии Node.js"), (".pyenv/versions", "Версии Python"), (".rbenv/versions", "Версии Ruby"),
                         ("Library/Caches/org.swift.swiftpm", "Кэш SwiftPM"), ("Library/Developer/Xcode/Archives", "Архивы Xcode"), (".vagrant.d/boxes", "Образы Vagrant"), ("Library/Caches/ms-playwright", "Браузеры Playwright")]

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
