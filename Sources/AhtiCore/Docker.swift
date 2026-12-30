import BobukCore
import CryptoKit
import Foundation

/// The build cache of Docker: measured and pruned by Docker's own program, and only on this Mac.
///
/// `docker` talks to whatever its context and environment name, also to a server far away. So the connection is
/// worked out here first, from files and variables alone, and every command then gets the socket that was found
/// as its `--host`, with the settings of the person out of reach. Until a socket has passed, `docker` does not start.
public struct Docker: Sendable {
    /// Where the program may be, the first that is there wins.
    let programs: [String]
    let home: String
    /// Asked anew each time: what has changed since the measurement must show before a removal.
    let env: @Sendable () -> [String: String]
    /// Where `docker` looks when nothing is set.
    let usual: String

    public init(programs: [String], home: String, usual: String = "/var/run/docker.sock", env: @escaping @Sendable () -> [String: String]) {
        self.programs = programs; self.home = home; self.usual = usual; self.env = env
    }

    /// Programs started from Finder do not see the PATH of the shell.
    static func here(_ home: String) -> Docker {
        let env = ProcessInfo.processInfo.environment
        // A made-up home folder has a made-up Docker or none.
        if env["AHTI_HOME"] != nil { return Docker(programs: [env["AHTI_DOCKER"]].compactMap { $0 }, home: home) { ProcessInfo.processInfo.environment } }
        let dirs = ["/usr/local/bin", "/opt/homebrew/bin", "\(home)/.docker/bin", "\(home)/.orbstack/bin", "\(home)/.rd/bin", "/Applications/Docker.app/Contents/Resources/bin"]
        let shell = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        return Docker(programs: (dirs + shell).map { "\($0)/docker" }, home: home) { ProcessInfo.processInfo.environment }
    }

    var program: String? { programs.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// Why there is nothing to prune.
    public enum Trouble: Error, Sendable, Equatable {
        case missing, remote, unknown, stopped, unreadable

        public var text: String {
            switch self {
            case .missing: L("The program docker was not found, so the build cache is not measured.")
            case .remote: L("Docker is connected to another computer. Ahti cleans the build cache only on this Mac.")
            case .unknown: L("Ahti cannot tell that this Docker connection stays on this Mac, so it leaves the build cache alone.")
            case .stopped: L("Docker is not running, so the build cache is not measured.")
            case .unreadable: L("Docker did not say how much its build cache takes.")
            }
        }
    }

    // MARK: The connection

    /// One socket file of this Mac. A restarted Docker makes a new one.
    public struct Endpoint: Sendable, Equatable {
        public var path: String, dev: Int32, ino: UInt64
        var host: String { "unix://\(path)" }
        /// The same in one word, so that a mark and the person's yes are about this connection and no other.
        public var order: String { "\(dev).\(ino)@\(host)" }

        init(path: String, dev: Int32, ino: UInt64) { self.path = path; self.dev = dev; self.ino = ino }
        init?(order: String) {
            guard let m = order.wholeMatch(of: /(-?\d+)\.(\d+)@unix:\/\/(\/.+)/), let dev = Int32(m.1), let ino = UInt64(m.2), !m.3.contains("/../") else { return nil }
            self.init(path: String(m.3), dev: dev, ino: ino)
        }
    }

    /// Sockets that the makers of Docker for the Mac document as their own, below the home folder. A socket alone
    /// proves nothing: ssh and Docker Offload give a server far away one too.
    private static func isKnown(_ rel: String) -> Bool {
        if [".docker/run/docker.sock", ".orbstack/run/docker.sock", ".rd/docker.sock", ".colima/docker.sock"].contains(rel) { return true }
        let p = rel.split(separator: "/", omittingEmptySubsequences: false)
        return switch (p.first, p.count) {
        case (".colima", 3): p[2] == "docker.sock"
        case (".config", 4): p[1] == "colima" && p[3] == "docker.sock"
        case (".lima", 4): p[2] == "sock" && p[3] == "docker.sock"
        default: false
        }
    }

    /// The address `docker` would use now, by its own order: DOCKER_HOST, DOCKER_CONTEXT, the chosen context, the usual socket.
    func address() throws(Trouble) -> String {
        let env = env()
        func set(_ name: String) -> String? { env[name].flatMap { $0.isEmpty ? nil : $0 } }
        // With TLS and no address it is a port, not the socket.
        let fallback = set("DOCKER_TLS_VERIFY") ?? set("DOCKER_TLS") == nil ? "unix://\(usual)" : "tcp://localhost:2376"
        if let host = set("DOCKER_HOST")?.trimmingCharacters(in: .whitespacesAndNewlines) { return host.isEmpty ? fallback : host == "unix://" ? "unix://\(usual)" : host }
        let folder = set("DOCKER_CONFIG") ?? "\(home)/.docker"
        guard folder.hasPrefix("/") else { throw .unknown }
        struct Config: Decodable { var currentContext: String? }
        var name = set("DOCKER_CONTEXT")
        if name == nil, FileManager.default.fileExists(atPath: "\(folder)/config.json") {
            guard let data = FileManager.default.contents(atPath: "\(folder)/config.json"), let config = try? JSONDecoder().decode(Config.self, from: data) else { throw .unknown }
            name = config.currentContext
        }
        guard let name, !name.isEmpty, name != "default" else { return fallback }
        struct Context: Decodable { struct End: Decodable { var Host: String? }; var Name: String, Endpoints: [String: End] }
        let id = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let data = FileManager.default.contents(atPath: "\(folder)/contexts/meta/\(id)/meta.json"), let context = try? JSONDecoder().decode(Context.self, from: data),
              context.Name == name, let host = context.Endpoints["docker"]?.Host, !host.isEmpty else { throw .unknown }
        return host
    }

    /// The socket behind that address. Reads files only and connects to nothing.
    func endpoint() throws(Trouble) -> Endpoint {
        let address = try address()
        guard address.hasPrefix("unix://") else { throw .remote }
        let path = String(address.dropFirst("unix://".count))
        guard path.hasPrefix("/"), let base = Self.real(home) else { throw .unknown }
        func known(_ p: String) -> Bool { [home, base].contains { p.hasPrefix($0 + "/") && Self.isKnown(String(p.dropFirst($0.count + 1))) } }
        let up = usual as NSString, plain = Self.real(up.deletingLastPathComponent).map { "\($0)/\(up.lastPathComponent)" }
        guard let real = Self.real(path) else { throw path == usual || known(path) ? .stopped : .unknown }
        guard real == plain || known(real) else { throw .unknown }
        var st = stat()
        guard lstat(real, &st) == 0 else { throw .stopped }
        guard st.st_mode & S_IFMT == S_IFSOCK, st.st_uid == getuid() || st.st_uid == 0 else { throw .unknown }
        return Endpoint(path: real, dev: st.st_dev, ino: st.st_ino)
    }

    private static func real(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// The last look before a removal: nil when `docker` would still talk to the very socket that was measured.
    func refuse(_ order: String) -> String? {
        guard let measured = Endpoint(order: order), (try? endpoint()) == measured else { return L("The Docker connection has changed since the build cache was measured. Nothing was deleted.") }
        return nil
    }

    // MARK: The program

    /// `--host` wins over every context.
    static func arguments(_ command: [String], at e: Endpoint) -> [String] { ["--host", e.host] + command }
    /// All unused build cache, which is what the estimate counts; images, containers and volumes are not a part of it.
    static let prune = ["builder", "prune", "--all", "--force"]

    static func environment(_ home: String, program: String) -> [String: String] {
        // An empty folder that belongs to macOS: no contexts, no aliases, no plugins of the person. With BuildKit on, `docker builder`
        // hands over to buildx, which has a choice of builders of its own; without it the command goes to this socket.
        ["HOME": home, "PATH": "\((program as NSString).deletingLastPathComponent):/usr/bin:/bin", "DOCKER_CONFIG": "/var/empty", "DOCKER_BUILDKIT": "0"]
    }

    // MARK: Measuring

    public struct Cache: Sendable, Equatable { public var endpoint: Endpoint, bytes: UInt64 }
    public typealias Reading = Result<Cache, Trouble>

    /// Asks for the estimate. Blocks. A Docker that hangs must not keep anyone waiting for long.
    public func measure(_ progress: Tally) -> Reading {
        guard let program else { return .failure(.missing) }
        let at: Endpoint
        do { at = try endpoint() } catch { return .failure(error) }
        let cancel = ChildProcessCancel(), clock = DispatchSource.makeTimerSource(queue: .global())
        clock.schedule(deadline: .now(), repeating: .milliseconds(100))
        clock.setEventHandler { if progress.stopped { cancel.cancel() } }
        clock.resume()
        defer { clock.cancel() }
        let end = ChildProcess.runBlocking(ChildProcessRequest(executable: program, arguments: Self.arguments(["system", "df", "--format", "{{json .}}"], at: at), environment: Self.environment(home, program: program),
                                                               workingDirectory: "/", timeLimit: 60), cancel: cancel)
        guard case .exited(0) = end.end else {
            // "Cannot connect to the Docker daemon", "failed to connect to the docker API"
            return .failure(end.stderrText.lowercased().contains("connect to the docker") ? .stopped : .unreadable)
        }
        return Self.reclaimable(end.stdoutText).map { .success(Cache(endpoint: at, bytes: $0)) } ?? .failure(.unreadable)
    }

    /// The build cache among the lines of `docker system df`.
    static func reclaimable(_ text: String) -> UInt64? {
        struct Line: Decodable { var `Type`: String, Reclaimable: String }
        let all = text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Line.self, from: Data($0.utf8)) }.filter { $0.Type == "Build Cache" }
        return all.count == 1 ? bytes(all[0].Reclaimable) : nil
    }

    /// "1.234GB" or "1.234GB (50%)", in thousands as Docker writes it.
    static func bytes(_ text: String) -> UInt64? {
        let units = ["B": 1.0, "kB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15]
        guard let m = text.wholeMatch(of: /(\d{1,4}(?:\.\d+)?)([kMGTP]?B)(?: \(\d+%\))?/), let n = Double(m.1), let unit = units[String(m.2)] else { return nil }
        return UInt64((n * unit).rounded())
    }

    // MARK: On the map

    /// It has no place on the disk of its own: it lies within Docker's disk, which stays a thing apart.
    public static let path = "Docker/build-cache"

    private static func item(_ bytes: UInt64) -> Item {
        var it = Item(name: L("Docker build cache"), path: path, what: L("Docker's estimate"), symbol: "shippingbox", after: L("The next builds take longer, because they make it again."), care: .regen, bytes: bytes)
        it.quiet = true
        it.placed = false
        it.by = .unknown
        return it
    }

    /// The way in from the first map; nil when there is nothing big to prune.
    public static func item(_ r: Reading) -> Item? {
        guard case .success(let cache) = r, cache.bytes >= smallest else { return nil }
        var it = item(cache.bytes)
        it.fixed = true
        it.opens = true
        return it
    }

    /// Without an estimate one can only look.
    static func inside(_ r: Reading) -> Inside {
        var out = Inside(tool: .docker)
        out.docker = r
        switch r {
        case .success(let cache):
            out.bytes = cache.bytes
            var it = item(cache.bytes)
            it.order = cache.endpoint.order
            out.keep([it])
        case .failure(let why): out.sealed = why.text
        }
        return out
    }

    /// What to say beside Docker's disk.
    public static func text(_ r: Reading) -> String {
        switch r {
        case .success(let cache) where cache.bytes == 0: L("Its build cache has nothing to give back.")
        case .success(let cache): L("Its build cache can give back about \(Amount.size(cache.bytes)).")
        case .failure(let why): why.text
        }
    }
}
