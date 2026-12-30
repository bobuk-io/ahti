import BobukCore

/// What the removal of the marked things gives back and what it costs, in words. It stands beside the
/// button that does it.
public struct RemovalSummary: Equatable, Sendable {
    /// The worst thing that can be said about what is marked, the strongest first.
    public enum Risk: Equatable, Sendable {
        /// Git knows of work that is nowhere else: the names, and what is wrong with the first one.
        case git(names: [String], first: String)
        /// The same, with a build among them that holds more than a build.
        case build(names: [String], first: String)
        /// `unchecked`: builds nobody has looked into yet.
        /// `leftover`: caches of apps that are no longer there to make them again.
        case own(Int), unknown(Int), leftover(Int), unchecked(Int), app(Int), regen
        /// Build cache: it comes back, but the builds pay for it.
        case slower

        public var text: String {
            switch self {
            case .git(let names, let first) where names.count == 1: "\(L("Not everything is saved in git")). \(L("“\(names[0])”")): \(first)."
            case .git(let names, _):
                L("Not everything is saved in git: \(names.prefix(3).joined(separator: ", ") + (names.count > 3 ? L(" and \(names.count - 3) more") : "")).")
            case .build(let names, let first) where names.count == 1: "\(L("Not everything marked can be made again")). \(L("“\(names[0])”")): \(first)."
            case .build(let names, _):
                L("Not everything marked can be made again: \(names.prefix(3).joined(separator: ", ") + (names.count > 3 ? L(" and \(names.count - 3) more") : "")).")
            case .own(let n): L(n, "%@ personal thing is marked. Nothing makes it again.|%@ personal things are marked. Nothing makes them again.")
            case .unknown(let n): L(n, "%@ unclear thing is marked. Look inside first.|%@ unclear things are marked. Look inside first.")
            case .leftover(let n): L(n, "%@ thing of a removed app is marked. It comes back only with the app.|%@ things of removed apps are marked. They come back only with the apps.")
            case .unchecked(let n): L(n, "%@ build is not looked into yet. That happens before the move.|%@ builds are not looked into yet. That happens before the move.")
            case .app(let n): L(n, "%@ app is marked. You can install it again.|%@ apps are marked. You can install them again.")
            case .regen: L("All of it comes back by itself: it downloads or builds again.")
            case .slower: L("It is deleted for good, and the next builds take longer.")
            }
        }
    }
    /// How loud the line is.
    public enum Alarm: Sendable { case none, warning, destructive }

    public let marked: Int
    public let listed: Int
    /// How big the marked things look.
    public let bytes: UInt64
    /// What their removal gives back; nil while it is being counted.
    public let frees: UInt64?
    /// The clones of all of them are known. Until then `frees` is only the most it can be.
    public let isExact: Bool
    public let risk: Risk?
    /// The program that deletes them, past the Trash.
    public let tool: String?
    /// The numbers are Docker's, and so is the disk that gets the space.
    private let isDocker: Bool

    /// `losses`: what git says would be lost, by thing. `leftovers`: what removed apps have left.
    public init(marked: [Item], listed: Int, frees: UInt64?, losses: [Item.ID: [String]] = [:], unchecked: Int = 0, leftovers: Set<Item.ID> = [], tool: Tool? = nil) {
        self.marked = marked.count
        self.listed = listed
        self.frees = frees
        self.tool = tool?.name
        isDocker = tool == .docker
        bytes = marked.reduce(0) { $0 + $1.bytes }
        isExact = marked.allSatisfy(\.tied)
        let worst = Self.strongest(marked, losses, unchecked, leftovers)
        risk = worst == .regen && tool == .docker ? .slower : worst
    }

    private static func strongest(_ marked: [Item], _ losses: [Item.ID: [String]], _ unchecked: Int, _ leftovers: Set<Item.ID>) -> Risk? {
        let unsaved = marked.filter { losses[$0.id]?.isEmpty == false }
        if let first = unsaved.first {
            let names = unsaved.map(\.name), what = losses[first.id, default: []].joined(separator: "; ")
            return unsaved.contains(where: \.build) ? .build(names: names, first: what) : .git(names: names, first: what)
        }
        func count(_ c: Care) -> Int { marked.count { $0.care == c } }
        if count(.own) > 0 { return .own(count(.own)) }
        if count(.unknown) > 0 { return .unknown(count(.unknown)) }
        let left = marked.count { leftovers.contains($0.id) }
        if left > 0 { return .leftover(left) }
        if unchecked > 0 { return .unchecked(unchecked) }
        if count(.app) > 0 { return .app(count(.app)) }
        return marked.isEmpty ? nil : .regen
    }

    public var isEmpty: Bool { marked == 0 }

    /// "Marked 3 of 12"
    public var count: String { isEmpty ? L("Nothing marked") : L("Marked \(marked) of \(listed)") }

    /// When the space comes free, and why it is less than the things look.
    public var explanation: String {
        if isEmpty { return "" }
        if isDocker { return L("Docker's estimate. The space comes free on Docker's disk; the Mac gets it when that disk shrinks.") }
        guard let frees else { return L("Counting what comes free…") }
        let when = switch (isExact, tool == nil) {
        case (true, true): L("Comes free when you empty the Trash.")
        case (false, true): L("At most. Comes free when you empty the Trash.")
        case (true, false): L("Comes free at once.")
        case (false, false): L("At most. Comes free at once.")
        }
        // Clones hide the truth.
        return Double(frees) < Double(bytes) * 0.9 ? "\(when) \(L("Looks like \(Amount.size(bytes)), but shares space with clones."))" : when
    }

    /// The line of its own under the numbers; nil when nothing is marked.
    public var warning: String? {
        guard let risk else { return nil }
        guard let tool else { return risk.text }
        return "\(L("\(tool) does this, past the Trash. It cannot be undone")). \(risk.text)"
    }

    public var alarm: Alarm {
        guard let risk else { return .none }
        if tool != nil { return .destructive }
        switch risk { case .git, .build, .own, .unknown, .leftover: return .warning; case .unchecked, .app, .regen, .slower: return .none }
    }
}

extension Item {
    /// `frees(_:)` of these is a plain sum: no two of them can hold the same clone. Else it takes time.
    public static func areApart(_ items: [Item]) -> Bool { items.lazy.filter { !$0.ties.open.isEmpty }.prefix(2).count < 2 }
}
