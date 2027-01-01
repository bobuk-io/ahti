import AhtiCore
import Darwin
import Foundation
import Observation

/// The time of the measurements; the tests bring their own.
struct ProcessClock: Sendable {
    /// Only goes forward and stands still while the Mac sleeps, as the processor time does.
    var now: @Sendable () -> Duration
    /// For the person: when the numbers were taken.
    var date: @Sendable () -> Date
    /// Ends early, with an error, when its task is cancelled.
    var sleep: @Sendable (Duration) async throws -> Void

    static let live: ProcessClock = {
        let start = SuspendingClock.now
        return ProcessClock(now: { start.duration(to: .now) }, date: { .now }, sleep: { try await Task.sleep(for: $0, tolerance: .milliseconds(200)) })
    }()
}

/// Gives every process of the moment. It blocks, and may give up when the tally is stopped.
typealias ProcessSource = @Sendable (Tally) -> Result<[ProcessReading], ProcessFailure>

/// The processes of this Mac, read about every two seconds and only while someone looks at them. What it knows is in
/// memory until the person looks away: nothing of it is saved, and no agent, service or scan history reads it.
@MainActor @Observable final class ProcessMonitor {
    /// From the end of one reading to the next one.
    static let pause = Duration.seconds(2)

    var query = ""
    var order = ProcessOrder.cpu
    /// The last measurement; nil before the first one, after a failure and while nobody looks.
    private(set) var list: [ProcessUsage]?
    /// When the list was taken.
    private(set) var date: Date?
    /// Why there is no list now.
    private(set) var failure: ProcessFailure?

    /// The mode is on.
    @ObservationIgnored var isChosen = false { didSet { follow() } }
    /// The window can be seen: not closed, not minimized, not hidden, not wholly behind others.
    @ObservationIgnored var isSeen = false { didSet { follow() } }
    /// The one task that reads and waits; nil while nothing is to be read.
    @ObservationIgnored private(set) var poll: Task<Void, Never>?
    private let clock: ProcessClock
    private let source: ProcessSource

    init(clock: ProcessClock = .live, source: @escaping ProcessSource = MacProcesses.read) { self.clock = clock; self.source = source }
    deinit { poll?.cancel() }

    var shown: [ProcessUsage] { order.sorted(ProcessUsage.search(list ?? [], query)) }

    private func follow() { if isChosen, isSeen { start() } else { stop() } }

    /// Ends everything at once. What is still on its way is thrown away, and the old numbers go: they are not about now.
    func stop() {
        poll?.cancel()
        poll = nil
        (list, date, failure) = (nil, nil, nil)
    }

    private func start() {
        guard poll == nil else { return }
        let clock = clock, source = source
        poll = Task { [weak self] in
            // A new start has nothing to compare with, and neither has the reading after a failure.
            var before: ProcessSnapshot?
            while !Task.isCancelled {
                let tally = Tally()
                let (date, got) = await withTaskCancellationHandler {
                    await offMain { (clock.date(), Result { ProcessSnapshot(at: clock.now(), readings: try source(tally).get()) }) }
                } onCancel: { tally.stop() }
                // A late answer. `stop` and this run on the main actor, so nothing comes between.
                guard !Task.isCancelled, self != nil else { return }
                self?.take(got, since: before, date)
                before = try? got.get()
                do { try await clock.sleep(Self.pause) } catch { return }
            }
        }
    }

    private func take(_ got: Result<ProcessSnapshot, any Error>, since before: ProcessSnapshot?, _ date: Date) {
        switch got {
        case .success(let now): (list, self.date, failure) = (now.usage(since: before), date, nil)
        case .failure(let why): (list, self.date, failure) = (nil, nil, why as? ProcessFailure ?? ProcessFailure(code: EIO))
        }
    }
}

/// Asks macOS. It only reads: names, numbers, processor time and resident memory.
enum MacProcesses {
    @Sendable static func read(_ tally: Tally) -> Result<[ProcessReading], ProcessFailure> {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], list: [kinfo_proc] = []
        // Processes may start between the two questions, so there is some room, and a few tries.
        for attempt in 1... {
            var size = 0
            guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else { return .failure(ProcessFailure(code: errno)) }
            list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 64)
            size = list.count * MemoryLayout<kinfo_proc>.stride
            if sysctl(&query, 3, &list, &size, nil, 0) == 0 { list.removeLast(list.count - size / MemoryLayout<kinfo_proc>.stride); break }
            guard errno == ENOMEM, attempt < 5 else { return .failure(ProcessFailure(code: errno)) }
        }
        // Nobody waits for the rest of it any more.
        let out = list.lazy.prefix { _ in !tally.stopped }.compactMap(reading)
        return list.isEmpty ? .failure(ProcessFailure(code: EIO)) : .success(Array(out))
    }

    /// Nil for a process that has ended meanwhile.
    private static func reading(_ p: kinfo_proc) -> ProcessReading? {
        let pid = p.kp_proc.p_pid, start = p.kp_proc.p_un.__p_starttime
        // It has ended and only waits for its parent to notice.
        guard p.kp_proc.p_stat != CChar(SZOMB) else { return nil }
        switch usage(of: pid) {
        case .success(let it): return it
        // Of the system or of another user: macOS says that it is there, and nothing more.
        case .failure(let why):
            if why.code == ESRCH { return nil }
            return ProcessReading(id: ProcessIdentity(pid: pid, started: micro(UInt64(start.tv_sec), UInt64(start.tv_usec))), name: name(of: pid) ?? text(p.kp_proc.p_comm), worked: nil, rss: nil)
        }
    }

    /// Start, time and memory come in one answer, so they belong to one process even when its number has just passed on.
    static func usage(of pid: pid_t) -> Result<ProcessReading, ProcessFailure> {
        var it = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        errno = 0
        guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &it, size) == size else { return .failure(ProcessFailure(code: errno)) }
        // The time comes in ticks of the processor: a nanosecond on Intel, about 42 of them on Apple silicon.
        let ticks = it.ptinfo.pti_total_user + it.ptinfo.pti_total_system
        let worked = Duration.nanoseconds(Int64(Double(ticks) * Double(base.numer) / Double(base.denom)))
        return .success(ProcessReading(id: ProcessIdentity(pid: pid, started: micro(it.pbsd.pbi_start_tvsec, it.pbsd.pbi_start_tvusec)),
                                       name: name(of: pid) ?? text(it.pbsd.pbi_name) ?? text(it.pbsd.pbi_comm), worked: worked, rss: it.ptinfo.pti_resident_size))
    }

    private static let base: mach_timebase_info_data_t = {
        var it = mach_timebase_info_data_t()
        mach_timebase_info(&it)
        return it
    }()

    private static func micro(_ seconds: UInt64, _ rest: UInt64) -> UInt64 { seconds * 1_000_000 + rest }

    /// The name of its file: the other names are cut after 15 or 31 letters.
    private static func name(of pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        guard length > 0 else { return nil }
        let name = (String(decoding: path.prefix(length).map(UInt8.init(bitPattern:)), as: UTF8.self) as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    /// A C array of letters is a tuple in Swift.
    private static func text<T>(_ letters: T) -> String? {
        let name = withUnsafeBytes(of: letters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return name.isEmpty ? nil : name
    }
}
