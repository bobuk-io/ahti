import BobukCore
import Foundation

/// One process for as long as it lives. macOS gives the number of a process that has ended to another one, so the
/// moment of its start belongs to it.
public struct ProcessIdentity: Hashable, Sendable {
    public var pid: Int32
    /// Microseconds since 1970.
    public var started: UInt64
    public init(pid: Int32, started: UInt64) { self.pid = pid; self.started = started }
}

/// What macOS has said about one process. Nil is what it did not say, never a zero.
public struct ProcessReading: Sendable, Equatable {
    public var id: ProcessIdentity
    public var name: String?
    /// The processor time of all its threads since its start.
    public var worked: Duration?
    /// Resident memory in bytes.
    public var rss: UInt64?
    public init(id: ProcessIdentity, name: String?, worked: Duration?, rss: UInt64?) { self.id = id; self.name = name; self.worked = worked; self.rss = rss }
}

/// Why there is no list at all.
public struct ProcessFailure: Error, Sendable, Equatable {
    public var code: Int32
    public init(code: Int32) { self.code = code }
}

/// Everything that ran at one moment of a clock that only goes forward. It lives in memory and is never written down.
public struct ProcessSnapshot: Sendable {
    public var at: Duration
    public var readings: [ProcessReading]
    public init(at: Duration, readings: [ProcessReading]) { self.at = at; self.readings = readings }

    /// What each process did since `before`. Who has ended is not here any more, and who was not there before, also
    /// another one with the same number, begins anew.
    public func usage(since before: ProcessSnapshot?) -> [ProcessUsage] {
        let known = Dictionary((before?.readings ?? []).map { ($0.id, $0) }) { a, _ in a }, elapsed = before.map { at - $0.at }
        return readings.map { r in
            ProcessUsage(id: r.id, name: r.name, cpu: ProcessUsage.CPU(now: r.worked, before: known[r.id]?.worked, elapsed: elapsed), rss: r.rss)
        }
    }
}

/// A line of the table.
public struct ProcessUsage: Identifiable, Sendable, Equatable {
    public enum CPU: Sendable, Equatable {
        /// One measurement says nothing about now; the next one will.
        case first
        /// 100 is one core that is busy all the time, so several threads can make more.
        case percent(Double)
        case unavailable

        init(now: Duration?, before: Duration?, elapsed: Duration?) {
            guard let now else { self = .unavailable; return }
            guard let before, let elapsed else { self = .first; return }
            // No time has passed, or a counter went back: there is no honest number.
            guard elapsed > .zero, now >= before else { self = .unavailable; return }
            self = .percent((now - before) / elapsed * 100)
        }

        /// For the order: what is not known stands at the end and is not a small number.
        var rank: Double { switch self { case .percent(let n): n; case .first: -1; case .unavailable: -2 } }
    }

    public var id: ProcessIdentity
    public var name: String?
    public var cpu: CPU
    public var rss: UInt64?
    public init(id: ProcessIdentity, name: String?, cpu: CPU, rss: UInt64?) { self.id = id; self.name = name; self.cpu = cpu; self.rss = rss }

    /// macOS has kept something about it to itself.
    public var isPartial: Bool { cpu == .unavailable || rss == nil }

    /// Those whose name fits what was typed, in the order of the list. Nothing typed is every process.
    public static func search(_ list: [ProcessUsage], _ text: String) -> [ProcessUsage] {
        let query = FuzzyQuery(text)
        return query.isEmpty ? list : list.filter { $0.name.map { query.match($0) != nil } ?? false }
    }

    // MARK: Words

    public var nameText: String { name ?? L("Name not available") }
    public var cpuText: String {
        switch cpu { case .first: L("Measuring…"); case .percent(let n): Self.percent(n, L10n.speech.locale); case .unavailable: L("Not available") }
    }
    public var rssText: String { rss.map { Amount.size($0) } ?? L("Not available") }

    static func percent(_ n: Double, _ locale: Locale) -> String {
        (n / 100).formatted(.percent.precision(.fractionLength(1)).grouping(.never).locale(locale))
    }
}

/// The order of the table, the highest first. Equal ones stand by name and number, so they do not jump about.
public enum ProcessOrder: Sendable, CaseIterable {
    case cpu, rss

    public func sorted(_ list: [ProcessUsage]) -> [ProcessUsage] {
        list.sorted { a, b in
            let (x, y) = switch self { case .cpu: (a.cpu.rank, b.cpu.rank); case .rss: (a.rss.map(Double.init) ?? -1, b.rss.map(Double.init) ?? -1) }
            if x != y { return x > y }
            switch (a.name, b.name) {
            case (_?, nil): return true
            case (nil, _?): return false
            case (let m?, let n?):
                let names = m.compare(n, options: [.caseInsensitive, .numeric])
                if names != .orderedSame { return names == .orderedAscending }
            case (nil, nil): break
            }
            return (a.id.pid, a.id.started) < (b.id.pid, b.id.started)
        }
    }
}
