@testable import Ahti
@testable import AhtiCore
import Foundation
import Testing

extension Home {
    func text(_ rel: String, _ text: String) throws {
        try file(rel, 0)
        try Data(text.utf8).write(to: URL(fileURLWithPath: "\(places.home)/\(rel)"))
    }
    func inside(_ rel: String) throws -> Inside { try #require(look(inside: item(rel), places, progress: Tally())) }
    func names(_ rel: String) throws -> Set<String> { Set(try inside(rel).items.map(\.name)) }
}

/// Every shelf on a made-up tree of the real layout.
@Suite struct ShelfTests {
    @Test(arguments: [
        (".cargo/registry", ["cache/index-1/serde_json-1.0.140.crate", "src/index-1/serde_json-1.0.140/a", "src/index-1/itoa-1.0.19/a"], ["serde_json", "itoa"]),
        (".cargo/git", ["db/tokio-0123456789abcdef/a", "checkouts/tokio-0123456789abcdef/a"], ["tokio"]),
        ("go/pkg/mod", ["rsc.io/quote@v1.5.2/a", "cache/download/rsc.io/quote/@v/v1.zip", "github.com/!burnt!sushi/toml@v1.0.0/a", "cache/download/sumdb/x"], ["rsc.io/quote", "github.com/BurntSushi/toml"]),
        (".bun/install/cache", ["left-pad@1.3.0@@@1/a", "left-pad/1.3.0@@@1", "@types/node@20.0.0@@@1/a", "39.npm"], ["left-pad", "@types/node"]),
        (".m2/repository", ["org/apache/maven/core/3.9/core-3.9.pom", "org/apache/maven/core/3.8/core-3.8.pom", "junit/junit/4/junit-4.pom"], ["org.apache.maven:core", "junit:junit"]),
        ("Library/Caches/Homebrew", ["downloads/0a--openssl@3-3.6.0.arm64_tahoe.bottle.tar.gz", "downloads/0b--openssl@3-3.6.0.bottle_manifest.json", "downloads/0c--Firefox 140.dmg", "api/x"], ["openssl@3", "Firefox 140"]),
        ("Library/Caches/Yarn/v6", ["npm-@babel-core-7.0.0-abc-integrity/a", "npm-left-pad-1.3.0-abc/a"], ["@babel-core", "left-pad"]),
        (".yarn/berry/cache", ["@babel-core-npm-7.0.0-abc-10.zip", "left-pad-npm-1.3.0-abc-10.zip"], ["@babel-core", "left-pad"]),
        (".pub-cache", ["hosted/pub.dev/http-1.2.0/a", "hosted/pub.dev/http-1.3.0/a"], ["http"]),
        ("Library/Caches/org.swift.swiftpm", ["repositories/swift-argument-parser-54a11a8d/a", "manifests/manifest.db", "artifacts/x"], ["swift-argument-parser", "Скачанные библиотеки"]),
        ("Library/Developer/Xcode/DerivedData", ["Blog-aohkrqyrpgdjvadvirhdwlbhvyfj/a", "ModuleCache.noindex/a"], ["Blog", "ModuleCache.noindex"]),
        ("Library/Developer/Xcode/Archives", ["2025-01-02/Blog 1.xcarchive/a"], ["Blog 1"]),
        ("Library/Caches/ms-playwright", ["chromium-1200/a", "chromium_headless_shell-1200/a"], ["Chromium 1200", "Chromium Headless Shell 1200"]),
        (".rustup/toolchains", ["stable-aarch64-apple-darwin/a", "1.80.0-aarch64-apple-darwin/a"], ["Rust stable", "Rust 1.80.0"]),
        (".nvm/versions/node", ["v20.1.0/a", "v22.0.0/a"], ["Node.js v20.1.0", "Node.js v22.0.0"]),
        (".sdkman/candidates", ["java/21.0.2-tem/a", "gradle/8.5/a"], ["java 21.0.2-tem", "gradle 8.5"]),
        (".gradle/wrapper/dists", ["gradle-8.5-bin/x/a"], ["Gradle 8.5"]),
        (".gradle/caches", ["8.5/a", "modules-2/a"], ["Кэш Gradle 8.5", "Библиотеки проектов"]),
        ("miniconda3", ["envs/ml/a", "pkgs/numpy/a", "bin/python"], ["ml", "Скачанные пакеты"]),
        (".lmstudio/models", ["org/llama/a.gguf"], ["org/llama"]),
        (".vagrant.d/boxes", ["hashicorp-VAGRANTSLASH-bionic64/1/a"], ["hashicorp/bionic64"]),
        ("Library/Application Support/minecraft", ["saves/Дом/level.dat", "assets/a", "options.txt"], ["Дом", "Звуки и текстуры"]),
        ("site/node_modules", ["react/a", "@types/node/a", ".bin/x"], ["react", "@types/node", ".bin"]),
        ("mono/node_modules", [".pnpm/react@19.0.0/a", ".pnpm/@types+node@20.0.0/a", ".pnpm/node_modules/x"], ["react", "@types/node"]),
    ] as [(String, [String], [String])])
    func aShelfNamesItsThings(_ rel: String, _ files: [String], _ names: [String]) throws {
        let h = try Home()
        for f in files { try h.file("\(rel)/\(f)") }
        let got = try h.inside(rel)
        #expect(Set(got.items.map(\.name)) == Set(names))
        // What the rules allow to look at they also allow to remove, unless the folder is only for looking.
        for it in got.items { #expect((h.remover.refuse(it) == nil) == (got.sealed == nil), "\(it.path)") }
        #expect((got.sealed != nil) == rel.hasSuffix("node_modules"))
        #expect(got.items.allSatisfy { !$0.safe || $0.care == .regen })
    }

    @Test func aRustTargetIsShownByBuild() throws {
        let h = try Home()
        for f in ["Cargo.toml", "target/CACHEDIR.TAG", "target/debug/deps/a", "target/debug/build/a", "target/debug/incremental/a", "target/debug/.cargo-lock", "target/release/deps/a",
                  "target/aarch64-apple-ios/debug/deps/a", "target/doc/a"] { try h.file("crate/\(f)") }
        let got = try h.inside("crate/target")
        #expect(Set(got.items.map(\.name)) == ["Отладочная сборка", "Отладочная сборка, ускоритель", "Сборка для выпуска", "Отладочная сборка для aarch64-apple-ios", "Документация"])
        let r = h.remover.sweep([try #require(got.items.first { $0.name == "Отладочная сборка" })])
        #expect(r.moved.count == 1 && !h.exists("crate/target/debug/deps") && h.exists("crate/target/debug/incremental/a") && h.exists("crate/target/debug/.cargo-lock"))
        #expect(h.remover.restore(r.moved).back.count == 1 && h.exists("crate/target/debug/deps/a") && h.exists("crate/target/debug/build/a"))
        // A folder that is only called so is an ordinary folder.
        try h.file("photos/target/debug/deps/a")
        #expect(try h.names("photos/target") == ["debug"])
    }

    @Test func aSwiftBuildIsShownByPart() throws {
        let h = try Home()
        for f in ["Package.swift", ".build/arm64-apple-macosx/debug/a", ".build/arm64-apple-macosx/release/a", ".build/checkouts/x/a", ".build/repositories/x/a", ".build/build.db"] { try h.file("tool/\(f)") }
        #expect(try h.names("tool/.build") == ["Отладочная сборка", "Сборка для выпуска", "Исходники пакетов"])
    }

    @Test func readOnlyGoModulesGoToTheTrash() throws {
        let h = try Home()
        try h.file("go/pkg/mod/rsc.io/quote@v1.5.2/a"); try h.file("go/pkg/mod/cache/download/rsc.io/quote/@v/v1.zip")
        let dir = "\(h.places.home)/go/pkg/mod/rsc.io/quote@v1.5.2"
        chmod(dir, 0o555)
        let r = h.remover.sweep([try #require(h.inside("go/pkg/mod").items.first)])
        #expect(r.moved.count == 1 && r.moved.first?.places.count == 2 && !FileManager.default.fileExists(atPath: dir))
    }

    @Test func aSteamGameGoesWithItsManifest() throws {
        let h = try Home(), steam = "Library/Application Support/Steam"
        let played = Int(Date.now.timeIntervalSince1970) - 500 * day
        try h.text("\(steam)/steamapps/appmanifest_620.acf", "\"AppState\"\n{\n\t\"appid\"\t\t\"620\"\n\t\"name\"\t\t\"Portal 2\"\n\t\"installdir\"\t\t\"Portal2\"\n\t\"LastPlayed\"\t\t\"\(played)\"\n}\n")
        try h.file("\(steam)/steamapps/common/Portal2/data", 900_000); try h.file("\(steam)/config/x")
        let got = try h.inside(steam), game = try #require(got.items.first)
        #expect(got.items.count == 1 && game.name == "Portal 2" && game.idle == 500 && game.by == .opened && got.closes?.name == "Steam")
        #expect(h.remover.sweep([game]).moved.count == 1)
        #expect(!h.exists("\(steam)/steamapps/common/Portal2") && !h.exists("\(steam)/steamapps/appmanifest_620.acf") && h.exists("\(steam)/config/x"))
    }

    @Test func onlyWhatFinalCutMakesAgainCanLeaveItsLibrary() throws {
        let h = try Home(), lib = "Movies/Film.fcpbundle"
        for f in ["Day 1/Render Files/a", "Day 1/Transcoded Media/a", "Day 1/Original Media/a", "CurrentVersion.flexolibrary"] { try h.file("\(lib)/\(f)") }
        let got = try h.inside(lib)
        #expect(Set(got.items.map(\.name)) == ["Day 1: рендер", "Day 1: копии для монтажа"] && got.closes != nil)
        #expect(got.items.allSatisfy { h.remover.refuse($0) == nil })
        for part in ["Day 1/Original Media", "Day 1", "CurrentVersion.flexolibrary", "Day 1/Render Files/a"] { #expect(!Rules.mayRemove("\(lib)/\(part)")) }
    }

    @Test func anAndroidEmulatorGoesWholeAndOnlyWhenItIsClosed() throws {
        let h = try Home(), avd = ".android/avd"
        try h.text("\(avd)/Pixel_8.avd/config.ini", "avd.ini.displayname = Pixel 8\nimage.sysdir.1 = system-images/android-34/google_apis/arm64-v8a/\n")
        try h.file("\(avd)/Pixel_8.avd/userdata.img", 900_000); try h.file("\(avd)/Pixel_8.ini", 100)
        let it = try #require(h.inside(avd).items.first)
        #expect(it.name == "Pixel 8, Android API 34" && it.care == .own && it.parts.count == 2)
        try h.file("\(avd)/Pixel_8.avd/hardware-qemu.ini.lock", 1)
        #expect(h.remover.refuse(it) == "Эмулятор запущен, сначала закройте его")
        try FileManager.default.removeItem(atPath: "\(h.places.home)/\(avd)/Pixel_8.avd/hardware-qemu.ini.lock")
        let r = h.remover.sweep([it])
        #expect(r.moved.count == 1 && !h.exists("\(avd)/Pixel_8.ini"))
        #expect(h.remover.restore(r.moved).back.count == 1 && h.exists("\(avd)/Pixel_8.ini") && h.exists("\(avd)/Pixel_8.avd/userdata.img"))
    }

    /// The second part cannot go, so the first one comes back.
    @Test func aThingOfTwoPartsIsNeverHalved() throws {
        let h = try Home()
        try h.file(".cargo/registry/cache/i/itoa-1.0.1.crate"); try h.file(".cargo/registry/src/i/itoa-1.0.1/a")
        let it = try #require(h.inside(".cargo/registry").items.first), trash = h.trash
        nonisolated(unsafe) var n = 0
        let remover = Remover(places: h.places) { url in
            n += 1
            if n == 2 { throw CocoaError(.fileWriteNoPermission) }
            let to = URL(fileURLWithPath: "\(trash)/\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        #expect(remover.sweep([it]).refused.count == 1)
        #expect(h.exists(".cargo/registry/cache/i/itoa-1.0.1.crate") && h.exists(".cargo/registry/src/i/itoa-1.0.1/a"))
    }

    @Test(arguments: [".cargo/bin/cargo", ".rustup/settings.toml", ".android/adbkey", "Library/Android/other", "Library/Developer/Xcode/UserData/KeyBindings", ".swiftpm/configuration"])
    func whatKeepsToolsAliveIsHidden(_ rel: String) { #expect(!Rules.mayRemove(rel)) }

    @Test func aStrangeUvCacheIsOnlyForLooking() throws {
        let h = try Home()
        try h.file(".cache/uv/store-v9/a")
        let got = try h.inside(".cache/uv")
        #expect(got.tool == nil && got.sealed != nil && got.items.allSatisfy { h.remover.refuse($0) != nil })
    }

    @Test func foldersOfProgramsGetTheirNames() {
        #expect(Rules.bundleIDs("/h/Library/Caches/com.spotify.client") == ["com.spotify.client"])
        #expect(Rules.bundleIDs("/h/Library/Group Containers/ABCDE12345.com.foo.app.helper") == ["com.foo.app.helper", "com.foo.app"])
        #expect(Rules.bundleIDs("/h/Library/Caches/pip").isEmpty && Rules.bundleIDs("/h/com.a.b").isEmpty)
    }
}

/// Programs that remove their own things, played by scripts.
@Suite struct ToolTests {
    /// Runs the clean with a script that writes down what it was told.
    func said(_ h: Home, _ tool: Tool, _ orders: [String], in rel: String) async throws -> String {
        let log = "\(h.trash)/said"
        let program = try h.dir.executable("bin/tool", script: "#!/bin/sh\necho \"$@\" >> '\(log)'\n").path
        #expect(await h.remover.clean(orders, in: "\(h.places.home)/\(rel)", by: tool, program: program) == nil)
        return try String(contentsOfFile: log, encoding: .utf8).replacingOccurrences(of: h.places.home, with: "~")
    }

    @Test func ollamaModelsMayShareALayer() async throws {
        let h = try Home(), base = ".ollama/models"
        for (n, size) in [("a", 900_000), ("b", 500_000), ("c", 300_000)] { try h.file("\(base)/blobs/sha256-\(n)", size) }
        func manifest(_ l: [String]) -> String { "{\"layers\":[" + l.map { "{\"digest\":\"sha256:\($0)\",\"size\":1}" }.joined(separator: ",") + "]}" }
        try h.text("\(base)/manifests/registry.ollama.ai/library/llama3/8b", manifest(["a", "b"]))
        try h.text("\(base)/manifests/registry.ollama.ai/library/llama3/tuned", manifest(["a", "c"]))
        try h.text("\(base)/manifests/registry.ollama.ai/me/mine/latest", manifest(["c"]))
        let got = try h.inside(".ollama")
        #expect(got.tool == .ollama && got.items.map(\.name) == ["llama3:8b", "llama3:tuned", "me/mine:latest"])
        // The shared layer is free only when both models go.
        #expect(got.items[0].frees < 600_000 && Item.frees(Array(got.items.prefix(2))) >= 1_400_000)
        #expect(try await said(h, .ollama, ["llama3:8b"], in: ".ollama") == "rm llama3:8b\n")
    }

    @Test func simulatorsAreShownByNameAndSystem() async throws {
        let h = try Home(), base = "Library/Developer/CoreSimulator/Devices", id = "CB1E033E-3D89-41ED-BD02-27BD15655345"
        try h.file("\(base)/\(id)/data/x", 500_000)
        try h.text("\(base)/device_set.plist", "")
        let booted = Date.now.addingTimeInterval(-Double(90 * day))
        try (["name": "iPhone 17", "runtime": "com.apple.CoreSimulator.SimRuntime.iOS-26-3", "lastBootedAt": booted] as NSDictionary).write(to: URL(fileURLWithPath: "\(h.places.home)/\(base)/\(id)/device.plist"))
        let got = try h.inside(base), it = try #require(got.items.first)
        #expect(got.tool == .simulators && it.name == "iPhone 17, iOS 26.3" && it.idle == 90 && it.by == .opened)
        #expect(try await said(h, .simulators, [id], in: base) == "simctl --set ~/\(base) delete \(id)\n")
    }

    @Test func theSystemsOfSimulatorsComeFromXcode() async throws {
        let h = try Home(), log = "\(h.trash)/said"
        let json = #"{"A":{"identifier":"FD4A2196-927A-49B5-AFEC-FEB1F4D46810","version":"26.3.1","sizeBytes":8393503393,"deletable":true,"lastUsedAt":"2025-01-01T00:00:00Z","runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-3"}}"#
        let xcrun = try h.dir.executable("bin/xcrun", script: "#!/bin/sh\n[ \"$3\" = list ] && echo '\(json)' || echo \"$@\" > '\(log)'\n").path
        var places = h.places
        places.xcrun = xcrun
        let it = try #require(systems(places))
        #expect(it.bytes == 8_393_503_393 && !it.safe && it.fixed && Remover(places: places).refuse(it) != nil)
        let got = try #require(look(inside: it, places, progress: Tally()))
        #expect(got.items.map(\.name) == ["iOS 26.3.1"])
        #expect(await Remover(places: places).clean(got.items.compactMap(\.order), in: it.path, by: .systems, program: xcrun) == nil)
        #expect(try String(contentsOfFile: log, encoding: .utf8) == "simctl runtime delete FD4A2196-927A-49B5-AFEC-FEB1F4D46810\n")
        #expect(scan(h.places, progress: Tally()).isEmpty && systems(h.places) == nil)
    }

    @Test func theAndroidSdkIsShownByPackage() async throws {
        let h = try Home(), sdk = "Library/Android/sdk"
        func package(_ rel: String, _ id: String) throws { try h.file("\(sdk)/\(rel)/big", 400_000); try h.text("\(sdk)/\(rel)/package.xml", "<r><localPackage path=\"\(id)\" obsolete=\"false\"/></r>") }
        try package("system-images/android-34/google_apis/arm64-v8a", "system-images;android-34;google_apis;arm64-v8a")
        try package("ndk/27.0.1", "ndk;27.0.1"); try package("emulator", "emulator")
        let got = try h.inside(sdk)
        #expect(got.tool == .androidSDK && Set(got.items.map(\.name)) == ["Android API 34, google apis, arm64-v8a", "NDK 27.0.1", "Программа эмулятора"])
        #expect(try await said(h, .androidSDK, ["ndk;27.0.1"], in: sdk) == "--sdk_root=~/\(sdk) --uninstall ndk;27.0.1\n")
    }

    @Test func theNpmCacheIsShownByPackage() async throws {
        let h = try Home(), cache = ".npm/_cacache", key = "make-fetch-happen:request-cache:https://registry.npmjs.org/"
        func add(_ n: Int, _ url: String, _ bytes: Int) throws {
            let sum = Data(repeating: UInt8(n), count: 64), hex = String(repeating: String(format: "%02x", n), count: 62)
            try h.file("\(cache)/content-v2/sha512/\(hex.prefix(2))/\(hex.prefix(2))/\(hex.dropFirst(0))", bytes)
            try h.text("\(cache)/index-v5/00/0\(n)/x", "\nabc\t{\"key\":\"\(key)\(url)\",\"integrity\":\"sha512-\(sum.base64EncodedString())\",\"time\":1700000000000}\n")
        }
        try add(1, "react/-/react-19.0.0.tgz", 700_000); try add(2, "react", 300_000); try add(3, "@babel%2fcore", 200_000); try add(4, "gone", 100_000)
        try h.text("\(cache)/index-v5/00/09/x", "\nabc\t{\"key\":\"\(key)gone\",\"integrity\":null}\n")
        try FileManager.default.removeItem(atPath: "\(h.places.home)/\(cache)/index-v5/00/04")
        let got = try h.inside(cache)
        #expect(got.tool == .npm && got.items.map(\.name) == ["react", "@babel/core"] && got.items[0].bytes >= 1_000_000)
        #expect(try await said(h, .npm, ["react"], in: cache) == "cache clean --cache ~/.npm \(key)react \(key)react/-/react-19.0.0.tgz\n")
    }

    @Test func huggingFaceUsesItsToolOnlyWithASharedStore() async throws {
        let h = try Home(), hub = ".cache/huggingface/hub"
        try h.file("\(hub)/models--openai--whisper/blobs/x", 300_000)
        #expect(try h.inside(".cache/huggingface").tool == nil)
        #expect(try h.names(".cache/huggingface") == ["openai/whisper"])
        try h.file("\(hub)/blobs/ab/abcd", 900_000)
        try FileManager.default.createSymbolicLink(atPath: "\(h.places.home)/\(hub)/models--openai--whisper/blobs/y", withDestinationPath: "../../blobs/ab/abcd")
        let got = try h.inside(".cache/huggingface")
        #expect(got.tool == .huggingFace && got.items.first?.bytes ?? 0 >= 1_200_000)
        #expect(try await said(h, .huggingFace, ["model/openai/whisper"], in: ".cache/huggingface") == "cache rm model/openai/whisper --yes --cache-dir ~/\(hub)\n")
    }

    @Test func noNameCanBecomeAnOption() {
        for tool in Tool.allCases { for bad in ["--all", "-a", "", "all it", "a;rm -rf /", "../x"] { #expect(!tool.names(bad), "\(tool) \(bad)") } }
    }

    /// The program said "done" and did nothing: the window must not repeat that.
    @MainActor @Test func theDiskIsBelievedAndNotTheAnswer() async throws {
        let h = try Home()
        try h.file(".local/share/uv/tools/ruff/uv-receipt.toml", 100); try h.file(".local/share/uv/tools/ruff/bin", 500_000)
        let uv = try h.dir.executable("home/.local/bin/uv", script: "#!/bin/sh\nexit 0\n")
        #expect(FileManager.default.isExecutableFile(atPath: uv.path))
        let m = Model(places: h.places, remover: h.remover, key: { "" })
        m.level.items = [try h.item(".local/share/uv/tools")]
        await m.enter(m.level.items[0])
        m.toggle(try #require(m.level.items.first))
        await m.sweep()
        #expect(m.asksTool)
        if ProcessInfo.processInfo.environment["AHTI_UV"] == nil { await m.cleanByTool() }
        #expect(m.level.items.count == 1 && m.note == "uv не убрал: ruff.")
    }

    @MainActor @Test func aRunningProgramIsClosedFirst() async throws {
        let h = try Home()
        try h.file("Movies/F.fcpbundle/E/Render Files/a", 500_000)
        let m = Model(places: h.places, remover: h.remover, key: { "" }, mac: Mac(appName: { _ in nil }, runs: { $0.contains("com.apple.FinalCut") }))
        m.level.items = [try h.item("Movies/F.fcpbundle")]
        await m.enter(m.level.items[0])
        m.toggle(try #require(m.level.items.first))
        await m.sweep()
        #expect(m.note == "Сначала закройте Final Cut Pro." && h.exists("Movies/F.fcpbundle/E/Render Files/a"))
    }

    /// The real programs on a prepared home folder: AHTI_REAL_HOME. Everything they own there goes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AHTI_REAL_HOME"] != nil), arguments: [".npm/_cacache", ".local/share/uv/tools", "Library/Developer/CoreSimulator/Devices", "Library/Android/sdk"])
    func theRealProgramsRemoveTheirOwn(_ rel: String) async throws {
        let places = Places(home: ProcessInfo.processInfo.environment["AHTI_REAL_HOME"]!, apps: "/nonexistent", xcrun: "/usr/bin/xcrun")
        var it = Item(name: rel, path: "\(places.home)/\(rel)", care: .regen, bytes: 1)
        it.opens = true; it.folder = true
        let got = try #require(look(inside: it, places, progress: Tally())), tool = try #require(got.tool), one = try #require(got.items.first)
        let program = try #require(tool.find(places, folder: it.path))
        #expect(await Remover(places: places).clean([one.order!], in: it.path, by: tool, program: program) == nil)
        let after = look(inside: it, places, progress: Tally())
        print("\(rel): \(got.items.map(\.name)) -> \(after?.items.map(\.name) ?? [])")
        #expect(after?.tool != tool || after?.items.contains { $0.id == one.id } == false)
    }
}
