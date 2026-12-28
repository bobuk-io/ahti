import BobukCore
import Foundation

/// The two scales of the map and the rule its corner sets. 0 to 1 from the left and from the bottom.
public struct Scale: Sendable, Equatable {
    public var low: Double
    public var high: Double
    /// Days at the right end.
    public var longest: Double

    public init(low: Double, high: Double, longest: Double = 1096) { self.low = low; self.high = high; self.longest = longest }
    public static let whole = Scale(low: Double(smallest), high: 240e9)

    public static func fitting(_ items: [Item], whole: Bool) -> Scale {
        let biggest = items.map(\.bytes).max() ?? 0
        if whole { return Scale(low: Double(smallest), high: max(240e9, Double(biggest) * 1.4)) }
        let low = floor(biggest: biggest)
        // Dates like 1980 come from archives, not from use; such things stand at the right end.
        let oldest = items.map(\.idle).filter { $0 < 3650 }.max() ?? 0
        return Scale(low: low, high: max(low * 20, Double(biggest) * 1.6), longest: max(7, (Double(oldest) * 1.1).rounded(.up)))
    }

    /// The smallest thing worth a dot next to the biggest one: 1, 2 or 5 of its order.
    static func floor(biggest: UInt64) -> Double {
        let raw = max(1000, Double(biggest) / 2000)
        let unit = pow(10, Foundation.floor(log10(raw)))
        return (raw / unit >= 5 ? 5 : raw / unit >= 2 ? 2 : 1) * unit
    }

    private func clip(_ v: Double) -> Double { min(1, max(0, v)) }
    public func x(_ idle: Int) -> Double { clip((Double(idle) / longest).squareRoot()) }
    public func y(_ bytes: UInt64) -> Double { clip(log(max(Double(bytes), 1) / low) / log(high / low)) }

    /// The very left is any age, the very bottom is everything on the map.
    public func age(atX x: Double) -> Int { let k = clip(x); return Int((k * k * longest).rounded()) }
    public func bytes(atY y: Double, fine: Bool = false) -> UInt64 {
        let raw = low * exp(clip(y) * log(high / low))
        // Two digits are enough to read and to compare: 1,3 GB, 27 GB. Close up they would jump.
        let unit = pow(10, Foundation.floor(log10(raw)) - (fine ? 2 : 1))
        return UInt64(max(low, (raw / unit).rounded() * unit))
    }

    /// 1, 2, 5, 10… within the scale, from its low end.
    public var sizes: [UInt64] { [UInt64(low)] + marks([1, 2, 5]) }

    private func marks(_ steps: [Double]) -> [UInt64] {
        var out: [UInt64] = [], unit = pow(10, Foundation.floor(log10(low)))
        while unit < high {
            for k in steps where k * unit > low && k * unit < high { out.append(UInt64((k * unit).rounded())) }
            unit *= 10
        }
        return out
    }

    public var ages: [Int] { [0, 1, 3, 7, 14, 30, 61, 91, 183, 274, 365, 548, 730, 1096, 1826].filter { Double($0) < longest } }

    /// The oldest first, then every younger one that has room. Closer up, months and days join in.
    public func ageLines(_ lens: Lens = .whole) -> [(days: Int, name: String)] {
        let named = [(1, L("day")), (3, L("3 days")), (7, L("week")), (14, L("2 weeks")), (30, L("month")), (91, L("3 months")), (183, L("6 months")), (365, L("year")),
                     (730, L("2 years")), (1096, L("3 years")), (1826, L("5 years"))]
        var sets = [Array(named.reversed())]
        if lens.isClose {
            sets.append((1...72).reversed().map { m in let d = Int((Double(m) * 30.4).rounded()); return (d, Amount.span(days: d)) })
            sets.append((1..<30).reversed().map { ($0, Amount.span(days: $0)) })
        }
        var out: [(days: Int, name: String)] = []
        for set in sets {
            for (d, name) in set where Double(d) < longest * 0.97 {
                let at = lens.across(x(d))
                if at > 0.08, at < 0.98 || !lens.isClose, out.allSatisfy({ abs(lens.across(x($0.days)) - at) > 0.11 }) { out.append((d, name)) }
            }
        }
        return out.sorted { $0.days < $1.days }
    }

    /// Few enough lines to read.
    public func sizeLines(_ lens: Lens = .whole) -> [UInt64] {
        var all = Array(sizes.dropFirst())
        if lens.isClose {
            let finer: [[Double]] = [[1, 2, 5], (1...9).map(Double.init), (10...99).map { Double($0) / 10 }]
            for steps in finer {
                all = marks(steps).filter { (0.03...0.99).contains(lens.up(y($0))) }
                if all.count > 2 { break }
            }
        }
        return all.enumerated().filter { $0.offset % max(1, Int((Double(all.count) / 5).rounded(.up))) == 0 }.map(\.element)
    }
}

/// The part of the map one looks at: its left bottom corner and its side, both of the whole map's 0 to 1.
public struct Lens: Sendable, Equatable {
    public private(set) var x = 0.0, y = 0.0, span = 1.0
    public static let whole = Lens()
    /// Closer than this the steps of a day and of two digits show.
    static let closest = 1.0 / 40

    public init() {}
    public var isClose: Bool { span < 1 }
    public var times: Double { 1 / span }

    /// From the whole map to the view and back.
    public func across(_ v: Double) -> Double { (v - x) / span }
    public func up(_ v: Double) -> Double { (v - y) / span }
    public func atX(_ u: Double) -> Double { x + min(1, max(0, u)) * span }
    public func atY(_ u: Double) -> Double { y + min(1, max(0, u)) * span }

    /// What lies at `u`, `v` of the view stays there.
    public mutating func zoom(_ factor: Double, u: Double = 0.5, v: Double = 0.5) {
        let u = min(1, max(0, u)), v = min(1, max(0, v)), at = (atX(u), atY(v))
        span = min(1, max(Self.closest, span / max(factor, 0.001)))
        if span > 0.995 { span = 1 }
        put(at.0 - u * span, at.1 - v * span)
    }

    /// By parts of the view.
    public mutating func move(_ du: Double, _ dv: Double) { put(x + du * span, y + dv * span) }

    /// Brings a point of the whole map into the view when it is outside.
    public mutating func show(_ px: Double, _ py: Double) {
        let seen = -1e-6...1 + 1e-6
        guard !seen.contains(across(px)) || !seen.contains(up(py)) else { return }
        put(px - span / 2, py - span / 2)
    }

    private mutating func put(_ nx: Double, _ ny: Double) { x = min(1 - span, max(0, nx)); y = min(1 - span, max(0, ny)) }
}

/// What a turn of the wheel or two fingers on a trackpad ask of the map.
public enum Wheel: Equatable, Sendable {
    case zoom(Double), move(dx: Double, dy: Double)

    /// `touch`: fingers on a surface and not a wheel. `inverted`: "natural" scrolling is on.
    public static func turn(dx: Double, dy: Double, precise: Bool, touch: Bool, inverted: Bool, option: Bool) -> Wheel? {
        if option || abs(dx) > abs(dy) {
            let k = precise ? 1.0 : 16
            return dx == 0 && dy == 0 ? nil : .move(dx: dx * k, dy: dy * k)
        }
        guard dy != 0 else { return nil }
        // A wheel turned away from oneself always comes closer; fingers follow the setting of the Mac.
        let away = inverted && !touch ? -dy : dy
        // The first notch of a slow wheel is reported as a tenth of a line.
        let step = precise ? min(40, max(-40, away)) * 0.01 : (away < 0 ? -1 : 1) * min(4, max(1, abs(away))) * 0.18
        return .zoom(exp(step))
    }
}
